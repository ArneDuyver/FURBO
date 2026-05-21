{-# LANGUAGE OverloadedStrings #-}

-- | Furbo.Mqtt
-- Lightweight MQTT helpers for FurboRunner.
--
-- Design:
--   * One TVar (Maybe ByteString) per subscribed topic — always holds the
--     latest payload, or Nothing before the first message.
--   * A shared TMVar () acts as a binary semaphore.  The MQTT callback does
--     a non-blocking tryPutTMVar after every write, so sense() wakes on the
--     very next STM commit — no threadDelay, no polling.
module Furbo.Mqtt
  ( TopicStore
  , buildTopicStore
  , connectFurbo
  , subscribeAll
  , publishFurbo
  , latestPayload
  , readSemaphore
  ) where

import           Control.Concurrent.STM  (TVar, TMVar, atomically,
                                          newTVarIO, writeTVar,
                                          takeTMVar, tryPutTMVar)
import qualified Data.ByteString.Lazy    as BL
import qualified Data.Map.Strict         as Map
import           Data.Maybe              (fromMaybe)
import qualified Data.Text               as T
import           Network.MQTT.Client     (MQTTClient,
                                          MessageCallback (..), connectURI,
                                          mqttConfig, publish, subscribe,
                                          _msgCB)
import           Network.MQTT.Topic      (Topic, mkFilter, mkTopic, unTopic)
import           Network.MQTT.Types      (subOptions)
import           Network.URI             (parseURI)

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------

-- | Maps each topic string to a TVar holding the latest raw payload.
type TopicStore = Map.Map String (TVar (Maybe BL.ByteString))

-- ---------------------------------------------------------------------------
-- Building the store
-- ---------------------------------------------------------------------------

-- | Allocate a TVar for each topic; return the store.
buildTopicStore :: [String] -> IO TopicStore
buildTopicStore topics = do
  pairs <- mapM (\t -> do v <- newTVarIO Nothing; return (t, v)) topics
  return (Map.fromList pairs)

-- ---------------------------------------------------------------------------
-- Connecting
-- ---------------------------------------------------------------------------

-- | Connect to the broker and register the message callback.
--   Every incoming message writes the payload into the corresponding TVar
--   and signals the semaphore (non-blocking tryPutTMVar, so it won't block
--   if sense has not consumed the previous signal yet).
connectFurbo :: String    -- ^ "mqtt://host:port"
             -> TMVar ()  -- ^ binary semaphore; sense blocks on this
             -> TopicStore
             -> IO MQTTClient
connectFurbo brokerUri semaphore store = do
  let cfg = mqttConfig { _msgCB = SimpleCallback (onMessage semaphore store) }
  case parseURI brokerUri of
    Nothing  -> error $ "FurboMqtt: invalid broker URI: " ++ brokerUri
    Just uri -> connectURI cfg uri

-- | Subscribe the client to every topic in the store.
subscribeAll :: MQTTClient -> TopicStore -> IO ()
subscribeAll mc store = do
  let mkF t = fromMaybe (error $ "FurboMqtt: invalid topic filter: " ++ t)
                         (mkFilter (T.pack t))
  let filters = map (\t -> (mkF t, subOptions)) (Map.keys store)
  _ <- subscribe mc filters []
  return ()

-- ---------------------------------------------------------------------------
-- Publishing
-- ---------------------------------------------------------------------------

-- | Publish a lazy ByteString to a topic.
publishFurbo :: MQTTClient -> String -> BL.ByteString -> IO ()
publishFurbo mc topicStr payload =
  case mkTopic (T.pack topicStr) of
    Nothing -> putStrLn $ "FurboMqtt: invalid publish topic: " ++ topicStr
    Just t  -> publish mc t payload False

-- ---------------------------------------------------------------------------
-- Reading
-- ---------------------------------------------------------------------------

-- | Return the TVar for a topic so callers can read it in their own STM block.
latestPayload :: TopicStore -> String -> TVar (Maybe BL.ByteString)
latestPayload store topicStr =
  fromMaybe (error $ "FurboMqtt: topic not in store: " ++ topicStr)
            (Map.lookup topicStr store)

-- | Block until at least one new message has arrived (semaphore take).
readSemaphore :: TMVar () -> IO ()
readSemaphore = atomically . takeTMVar

-- ---------------------------------------------------------------------------
-- Internal callback
-- ---------------------------------------------------------------------------

onMessage :: TMVar ()
          -> TopicStore
          -> MQTTClient
          -> Topic
          -> BL.ByteString
          -> [a]
          -> IO ()
onMessage semaphore store _mc topic payload _props = do
  let topicStr = T.unpack (unTopic topic)
  case Map.lookup topicStr store of
    Just var -> atomically $ do
      writeTVar var (Just payload)
      _ <- tryPutTMVar semaphore ()
      return ()
    Nothing  -> return ()   -- message on untracked topic; ignore
