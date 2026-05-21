{-# LANGUAGE OverloadedStrings #-}

-- | FurboRunner — main entry point
--
-- Startup sequence:
--  1. Load config from .env + configuration.yml
--  2. Build TopicStore (one TVar per input topic)
--  3. Connect to MQTT broker; register callbacks
--  4. Subscribe to all input topics (+ sim-time topic if simulationMode)
--  5. Wait until all required topics have sent at least one message
--  6. Run Yampa reactimate loop:
--       sense   → blocks on semaphore (no threadDelay)
--       actuate → publish OutputState JSON
module Main where

import           Control.Concurrent.STM   (newEmptyTMVarIO)
import           Network.MQTT.Client      (normalDisconnect)
import           FRP.Yampa                (reactimate)
import           System.IO                (hSetBuffering, BufferMode (..), stdout, stderr)

import           Furbo.Config             (loadFurboConfig, FurboConfig (..),
                                           ControllerCfg (..))
import           Furbo.Mqtt               (buildTopicStore, connectFurbo,
                                           subscribeAll)
import           Furbo.Runner.Sense       (buildInputStore,
                                           initializeSense, sense,
                                           allInputTopics)
import           Furbo.Runner.Actuate     (actuate)
import           Controllogic             (mainSF)

main :: IO ()
main = do
  hSetBuffering stdout LineBuffering
  hSetBuffering stderr LineBuffering
  cfgResult <- loadFurboConfig "./config/.env" "./config/configuration.yml"
  case cfgResult of
    Left err -> putStrLn $ "FurboRunner: config error: " ++ err
    Right fc -> do
      putStrLn $ "FurboRunner: connecting to " ++ mqttBrokerUri fc

      -- Semaphore: MQTT callback signals this; sense blocks on it
      sem <- newEmptyTMVarIO

      -- One TVar per topic
      let topics = allInputTopics fc
      store <- buildTopicStore topics

      -- Connect and register the per-message callback
      mc <- connectFurbo (mqttBrokerUri fc) sem store

      -- Subscribe after connection
      subscribeAll mc store

      putStrLn "FurboRunner: subscribed to all input topics"
      putStrLn $ "FurboRunner: waiting for required inputs: "
               ++ show (map controllerName (requiredControllers fc))

      -- Build InputStore (holds TVar for clock)
      inputStore <- buildInputStore store sem fc

      -- Reactimate
      let initAction    = initializeSense inputStore
          senseAction   = sense inputStore
          actuateAction = actuate mc (outputTopic fc)

      _ <- reactimate initAction senseAction actuateAction mainSF

      putStrLn "FurboRunner: reactimate loop ended"
      normalDisconnect mc
