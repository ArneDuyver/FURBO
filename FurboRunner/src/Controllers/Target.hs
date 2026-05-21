{-# LANGUAGE DeriveGeneric     #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Controllers.Target
-- Input type for the Target object.
-- Decodes the "target" key from the combined MQTT payload.
module Controllers.Target
  ( TargetState (..)
  , defaultTargetState
  , decodeTargetInput
  ) where

import           Data.Aeson       (FromJSON, Object, decode)
import           Data.Aeson.Types (parseMaybe, (.:))
import qualified Data.ByteString.Lazy as BL
import           GHC.Generics     (Generic)

data TargetState = TargetState
  { xCoorTarget :: Double
  , yCoorTarget :: Double
  , width       :: Double
  } deriving (Show, Generic)

instance FromJSON TargetState

defaultTargetState :: TargetState
defaultTargetState = TargetState
  { xCoorTarget = 0.0
  , yCoorTarget = 0.0
  , width       = 0.20
  }

-- | Decode TargetState from the combined merged payload.
-- The combined payload has structure: @{\"target\": {...}, ...}@
decodeTargetInput :: BL.ByteString -> (TargetState, Bool, String)
decodeTargetInput bs =
  case decode bs :: Maybe Object of
    Nothing  -> (defaultTargetState, True, "decodeTargetInput: invalid JSON")
    Just obj -> case parseMaybe (.: "target") obj of
      Nothing  -> (defaultTargetState, True, "decodeTargetInput: missing 'target' key")
      Just tgt -> (tgt, False, "")
