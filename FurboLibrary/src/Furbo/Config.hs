{-# LANGUAGE DeriveGeneric     #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Furbo.Config
-- Reads configuration.yml and .env, exposes FurboConfig used by FurboRunner.
module Furbo.Config
  ( ControllerCfg (..)
  , FurboConfig (..)
  , loadFurboConfig
  ) where

import           Data.Aeson           (Value (..))
import qualified Data.Aeson.Key       as AK
import qualified Data.Aeson.KeyMap    as KM
import           Data.List            (isPrefixOf)
import           Data.Maybe           (fromMaybe)
import qualified Data.Text            as T
import qualified Data.Vector          as V
import qualified Data.Yaml            as Yaml
import           GHC.Generics         (Generic)
import qualified System.Environment   as Env

-- ---------------------------------------------------------------------------
-- Public types
-- ---------------------------------------------------------------------------

-- | One entry under the top-level 'controllers' list in configuration.yml.
data ControllerCfg = ControllerCfg
  { controllerName  :: String   -- ^ e.g. "turtlebot", "target"
  , isCritical      :: Bool     -- ^ whether this source must arrive before the first tick
  } deriving (Show, Eq, Generic)

-- | Full runtime configuration consumed by FurboRunner.
data FurboConfig = FurboConfig
  { mqttBrokerUri     :: String          -- ^ "mqtt://host:port"
  , controllers       :: [ControllerCfg] -- ^ all input controllers
  , requiredControllers :: [ControllerCfg] -- ^ critical=true subset
  , outputTopic       :: String          -- ^ topic Runner publishes to
  , simulationMode    :: Bool            -- ^ true → use sim time from dedicated topic
  , simTimeTopic      :: String          -- ^ topic delivering {"simulationTime": <ms>}
  } deriving (Show, Generic)

-- ---------------------------------------------------------------------------
-- Loading
-- ---------------------------------------------------------------------------

-- | Load FurboConfig from a .env file and configuration.yml.
--
-- .env keys expected:
--   MQTT_BROKER_PROTOCOL   (optional, default "mqtt")
--   MQTT_BROKER_HOST
--   MQTT_BROKER_PORT
--   FURBO_OUTPUT_TOPIC
--   FURBO_SIM_TIME_TOPIC   (only needed when simulation=true in yml)
--
-- configuration.yml top-level keys:
--   simulation: true/false   (optional, default false)
--   controllers: [...]
loadFurboConfig :: FilePath  -- ^ path to .env
                -> FilePath  -- ^ path to configuration.yml
                -> IO (Either String FurboConfig)
loadFurboConfig envPath ymlPath = do
  fileVars <- parseEnvFile envPath
  procVars <- Env.getEnvironment
  -- Process env vars take precedence over .env file values
  let envVars = procVars ++ fileVars
      lookupEnv key = lookup key envVars

  -- MQTT broker URI
  let protocol = fromMaybe "mqtt" (lookupEnv "MQTT_BROKER_PROTOCOL")
  case (lookupEnv "MQTT_BROKER_HOST", lookupEnv "MQTT_BROKER_PORT") of
    (Nothing, _) -> return $ Left "Missing MQTT_BROKER_HOST in .env"
    (_, Nothing) -> return $ Left "Missing MQTT_BROKER_PORT in .env"
    (Just host, Just port) -> do
      let brokerUri = protocol ++ "://" ++ host ++ ":" ++ port

      case lookupEnv "FURBO_OUTPUT_TOPIC" of
        Nothing -> return $ Left "Missing FURBO_OUTPUT_TOPIC in .env"
        Just outTopic -> do

          -- Parse configuration.yml
          ymlResult <- Yaml.decodeFileEither ymlPath
          case ymlResult of
            Left err -> return $ Left ("YAML parse error: " ++ show err)
            Right (Object root) -> do
              let simMode = case KM.lookup "simulation" root of
                              Just (Bool b) -> b
                              _             -> False
              let simTopic = fromMaybe "furbo/simulation" (lookupEnv "FURBO_SIM_TIME_TOPIC")
              let ctrlsRaw = case KM.lookup "controllers" root of
                               Just (Array arr) -> V.toList arr
                               _                -> []
              let ctrls = concatMap parseController ctrlsRaw

              return $ Right FurboConfig
                { mqttBrokerUri       = brokerUri
                , controllers         = ctrls
                , requiredControllers = filter isCritical ctrls
                , outputTopic         = outTopic
                , simulationMode      = simMode
                , simTimeTopic        = simTopic
                }
            Right _ -> return $ Left "configuration.yml root is not a mapping"

-- ---------------------------------------------------------------------------
-- Internal helpers
-- ---------------------------------------------------------------------------

-- | Parse a single item inside the 'controllers' list.
-- Supports flat items:  { name: turtlebot, critical: true, ... }
parseController :: Value -> [ControllerCfg]
parseController (Object m) =
  let name     = textField "name"     m
      critical = boolField "critical" m
  in if null name then [] else [ControllerCfg { controllerName = name, isCritical = critical }]
parseController _ = []

textField :: T.Text -> KM.KeyMap Value -> String
textField key m = case KM.lookup (AK.fromText key) m of
  Just (String t) -> T.unpack t
  _               -> ""

boolField :: T.Text -> KM.KeyMap Value -> Bool
boolField key m = case KM.lookup (AK.fromText key) m of
  Just (Bool b) -> b
  _             -> False

-- | Minimal .env parser: strips comments, splits on first '='.
parseEnvFile :: FilePath -> IO [(String, String)]
parseEnvFile path = do
  content <- readFile path
  return . map parseLine . filter (not . skip) . lines $ content
  where
    skip l = null l' || "#" `isPrefixOf` l'
      where l' = dropWhile (== ' ') l
    parseLine l =
      let (k, rest) = break (== '=') l
      in (trim k, trim (drop 1 rest))
    trim s = reverse (dropWhile isWS (reverse (dropWhile isWS s)))
    isWS c = c `elem` (" \t\r" :: String)
