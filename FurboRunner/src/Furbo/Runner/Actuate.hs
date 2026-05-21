{-# LANGUAGE OverloadedStrings #-}

-- | Furbo.Runner.Actuate
-- Yampa actuate function: encodes the OutputState and publishes it via MQTT.
module Furbo.Runner.Actuate
  ( actuate
  ) where

import           Data.Aeson          (encode)
import           Network.MQTT.Client (MQTTClient)
import           Furbo.Mqtt          (publishFurbo)
import           Controllers.OutputState  (OutputState (..), debugString)

-- | Publish the OutputState JSON to the output topic.
--   Returns True when the FSM signals the runner to stop (debugString starts
--   with "STOPSIM").
actuate :: MQTTClient
        -> String        -- ^ output topic
        -> Bool          -- ^ Yampa's changed hint (unused)
        -> OutputState
        -> IO Bool
actuate mc outTopic _ outputState = do
  publishFurbo mc outTopic (encode outputState)
  let stop = take 7 (debugString outputState) == "STOPSIM"
  return stop
