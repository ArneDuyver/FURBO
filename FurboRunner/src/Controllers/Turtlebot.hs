{-# LANGUAGE DeriveGeneric     #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Controllers.Turtlebot
-- Input type for the Turtlebot robot.
-- Decodes the "turtlebot" key from the combined MQTT payload.
module Controllers.Turtlebot
  ( TurtlebotState (..)
  , defaultTurtlebotState
  , decodeTurtlebotInput
  ) where

import           Data.Aeson       (FromJSON, Object, decode)
import           Data.Aeson.Types (parseMaybe, (.:))
import qualified Data.ByteString.Lazy as BL
import           GHC.Generics     (Generic)

-- | Sensor and position data sent by the robot / simulator every tick.
data TurtlebotState = TurtlebotState
  { sensorFrontOne         :: Double
  , sensorFrontTwo         :: Double
  , sensorBackRight        :: Double
  , sensorFrontRight       :: Double
  , sensorBackLeft         :: Double
  , sensorFrontLeft        :: Double
  , sensorFrontOneDetect   :: Integer
  , sensorFrontTwoDetect   :: Integer
  , sensorBackRightDetect  :: Integer
  , sensorFrontRightDetect :: Integer
  , sensorBackLeftDetect   :: Integer
  , sensorFrontLeftDetect  :: Integer
  , xCoor :: Double
  , yCoor :: Double
  , zRot  :: Double
  } deriving (Show, Generic)

instance FromJSON TurtlebotState

defaultTurtlebotState :: TurtlebotState
defaultTurtlebotState = TurtlebotState
  { sensorFrontOne         = -1
  , sensorFrontTwo         = -1
  , sensorBackRight        = -1
  , sensorFrontRight       = -1
  , sensorBackLeft         = -1
  , sensorFrontLeft        = -1
  , sensorFrontOneDetect   = -1
  , sensorFrontTwoDetect   = -1
  , sensorBackRightDetect  = -1
  , sensorFrontRightDetect = -1
  , sensorBackLeftDetect   = -1
  , sensorFrontLeftDetect  = -1
  , xCoor = -1
  , yCoor = -1
  , zRot  = -1
  }

-- | Decode TurtlebotState from the combined merged payload.
-- The combined payload has structure: @{\"turtlebot\": {...}, ...}@
decodeTurtlebotInput :: BL.ByteString -> (TurtlebotState, Bool, String)
decodeTurtlebotInput bs =
  case decode bs :: Maybe Object of
    Nothing  -> (defaultTurtlebotState, True, "decodeTurtlebotInput: invalid JSON")
    Just obj -> case parseMaybe (.: "turtlebot") obj of
      Nothing -> (defaultTurtlebotState, True, "decodeTurtlebotInput: missing 'turtlebot' key")
      Just tb -> (tb, False, "")
