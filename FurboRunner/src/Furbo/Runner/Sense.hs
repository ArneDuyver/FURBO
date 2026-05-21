{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

-- | Furbo.Runner.Sense
--
-- Yampa @sense@ and @initialize@ implementations for FurboRunner.
--
-- == Blocking without threadDelay
-- Every MQTT callback calls @tryPutTMVar semaphore ()@ after writing the
-- latest payload into its topic's TVar.  The sense function calls
-- @atomically (takeTMVar semaphore)@, which blocks with zero CPU overhead
-- until the OS delivers a message.  No Windows timer inaccuracy involved.
--
-- == DTime — simulation mode
-- When @simulationMode = True@ in FurboConfig the simulator publishes
-- @{\"simulationTime\": \<ms\>}@ on the sim-time topic.
--
--   * The absolute value of simulationTime is arbitrary (sim may have been
--     running before the Runner starts).
--   * @prevSimTime@ is initialised to @(firstMs - 20)@ so the very first
--     DTime is exactly 0.020 s.
--   * Subsequent DTime = (currentMs - prevMs) / 1000.
--
-- == DTime — wall-clock mode
-- When @simulationMode = False@ the system clock is read via @getPOSIXTime@
-- (sub-millisecond precision).  No threadDelay, sense still wakes on MQTT.
module Furbo.Runner.Sense
  ( InputStore (..)
  , buildInputStore
  , initializeSense
  , sense
  , allInputTopics
  ) where

import           Control.Concurrent.STM  (TVar, TMVar, atomically,
                                          newTVarIO, readTVar, writeTVar,
                                          takeTMVar)
import           Data.Aeson              (Value (..), decode, encode)
import qualified Data.Aeson.KeyMap       as KM
import qualified Data.ByteString.Lazy    as BL
import qualified Data.Map.Strict         as Map
import           Data.Maybe              (mapMaybe, catMaybes)
import           Data.Time.Clock.POSIX   (getPOSIXTime)
import           FRP.Yampa               (DTime)
import           Furbo.Config            (FurboConfig (..), ControllerCfg (..))
import           Furbo.Mqtt              (TopicStore, latestPayload)

-- ---------------------------------------------------------------------------
-- InputStore
-- ---------------------------------------------------------------------------

-- | Runtime state carried across every sense call.
data InputStore = InputStore
  { topicStore  :: TopicStore
    -- ^ One TVar per subscribed topic; MQTT callbacks write here.
  , semaphore   :: TMVar ()
    -- ^ Binary semaphore; MQTT callback fires tryPutTMVar after each write.
    --   sense blocks on takeTMVar — no polling, no threadDelay.
  , prevTimeVar :: TVar Double
    -- ^ Previous timestamp in milliseconds.
    --   Sim mode  → previous simulationTime value from the sim-time topic.
    --   Wall mode → previous POSIX time * 1000.
  , furboConfig :: FurboConfig
  }

-- | Construct an InputStore after the TopicStore and semaphore exist.
buildInputStore :: TopicStore -> TMVar () -> FurboConfig -> IO InputStore
buildInputStore ts sem fc = do
  prevVar <- newTVarIO 0.0
  return InputStore
    { topicStore  = ts
    , semaphore   = sem
    , prevTimeVar = prevVar
    , furboConfig = fc
    }

-- ---------------------------------------------------------------------------
-- Topic name helpers
-- ---------------------------------------------------------------------------

-- | Canonical MQTT input topic for a controller name.
--   Must match whatever the robot driver / simulator publishes to.
controllerTopic :: String -> String
controllerTopic name = "furbo/input/" ++ name

-- | All topics this InputStore should subscribe to.
allInputTopics :: FurboConfig -> [String]
allInputTopics fc =
  map (controllerTopic . controllerName) (controllers fc)
  ++ [ simTimeTopic fc | simulationMode fc ]

-- ---------------------------------------------------------------------------
-- initialize (called once before reactimate loop)
-- ---------------------------------------------------------------------------

-- | Block until all required input topics have delivered at least one message.
--   Returns the first merged JSON payload to hand to reactimate's init action.
initializeSense :: InputStore -> IO BL.ByteString
initializeSense store = waitLoop
  where
    requiredTopics =
      map (controllerTopic . controllerName) (requiredControllers (furboConfig store))
      ++ [ simTimeTopic (furboConfig store) | simulationMode (furboConfig store) ]

    waitLoop = do
      -- Block until something arrives
      atomically (takeTMVar (semaphore store))

      -- Check which topics have data
      received <- atomically $ do
        let topics = Map.keys (topicStore store)
        statuses <- mapM (\t -> do
          mv <- readTVar (latestPayload (topicStore store) t)
          return (t, mv)) topics
        return [ t | (t, Just _) <- statuses ]

      if all (`elem` received) requiredTopics
        then do
          combined <- snapshotPayload store
          initClock store
          return combined
        else waitLoop

-- ---------------------------------------------------------------------------
-- sense (called on every Yampa step)
-- ---------------------------------------------------------------------------

-- | Yampa sense function.
--   Blocks until any subscribed topic delivers a new message, then returns
--   (DTime, Just mergedPayload).  The 'Bool' argument (reactimate's
--   "changed" hint) is ignored — we always return a fresh snapshot.
sense :: InputStore -> Bool -> IO (DTime, Maybe BL.ByteString)
sense store _ = do
  atomically (takeTMVar (semaphore store))
  combined <- snapshotPayload store
  dt       <- computeDTime store
  return (dt, Just combined)

-- ---------------------------------------------------------------------------
-- Internal helpers
-- ---------------------------------------------------------------------------

-- | Atomically read the latest payload of every topic and merge them into
--   a single flat JSON object.  Each controller's payload is expected to be
--   a JSON object; all keys are merged at the top level (later topics win
--   on collision, though collisions should never occur in practice).
snapshotPayload :: InputStore -> IO BL.ByteString
snapshotPayload store = do
  -- Exclude sim time topic: it carries timing metadata, not robot controller data.
  let simTop         = [ simTimeTopic (furboConfig store) | simulationMode (furboConfig store) ]
  let controllerTopics = filter (`notElem` simTop) (Map.keys (topicStore store))
  payloads <- atomically $
    mapM (\t -> readTVar (latestPayload (topicStore store) t)) controllerTopics
  let objects = mapMaybe decodeObj (catMaybes payloads)
  let merged  = foldr KM.union KM.empty objects
  return (encode (Object merged))
  where
    decodeObj bs = case decode bs of
      Just (Object o) -> Just o
      _               -> Nothing

-- | Read the sim clock value from the sim-time topic payload.
--   Returns 0 if the topic has no data yet (should not happen after init).
readSimTimeMs :: InputStore -> IO Double
readSimTimeMs store = do
  let simTop = simTimeTopic (furboConfig store)
  mv <- atomically (readTVar (latestPayload (topicStore store) simTop))
  return $ case mv >>= decode of
    Just (Object obj) ->
      case KM.lookup "simulationTime" obj of
        Just (Number n) -> realToFrac n
        _               -> 0.0
    _ -> 0.0

-- | Current wall time in milliseconds.
wallTimeMs :: IO Double
wallTimeMs = (* 1000) . realToFrac <$> getPOSIXTime

-- | Initialise prevTimeVar so the first DTime is meaningful.
initClock :: InputStore -> IO ()
initClock store
  | simulationMode (furboConfig store) = do
      ms <- readSimTimeMs store
      -- Pretend the previous tick was 20 ms earlier so DTime₀ = 0.020 s
      atomically $ writeTVar (prevTimeVar store) (ms - 20.0)
  | otherwise = do
      ms <- wallTimeMs
      atomically $ writeTVar (prevTimeVar store) ms

-- | Compute DTime and advance prevTimeVar.
computeDTime :: InputStore -> IO DTime
computeDTime store
  | simulationMode (furboConfig store) = do
      current <- readSimTimeMs store
      prev    <- atomically $ do
        p <- readTVar (prevTimeVar store)
        writeTVar (prevTimeVar store) current
        return p
      -- Guard against zero or negative delta (e.g. duplicate sim message)
      return (max 0.001 ((current - prev) / 1000.0))
  | otherwise = do
      current <- wallTimeMs
      prev    <- atomically $ do
        p <- readTVar (prevTimeVar store)
        writeTVar (prevTimeVar store) current
        return p
      return (max 0.001 ((current - prev) / 1000.0))
