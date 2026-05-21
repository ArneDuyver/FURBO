{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ImportQualifiedPost #-}

module ConfigParser
    ( ControllerDef (..)
    , MqttConfig (..)
    , defaultMqttConfig
    , parseYamlType
    , defaultForHaskellType
    , readControllerDefs
    , readMqttConfig
    ) where

import Data.Aeson            qualified as Aeson
import Data.Aeson.Key        qualified as K
import Data.Aeson.KeyMap     qualified as KM
import Data.ByteString.Char8 qualified as BS8
import Data.Char             (isSpace, toLower)
import Data.Text             qualified as T
import Data.Vector           qualified as V
import Data.Yaml             qualified as Yaml
import System.Directory      (doesFileExist)

trimStr :: String -> String
trimStr = dropWhile isSpace . reverse . dropWhile isSpace . reverse

-- ─────────────────────────────────────────────────────────────── Types ──────

data ControllerDef = ControllerDef
    { ctrlName    :: String
    , ctrlInputs  :: [(String, String)]   -- (fieldName, haskellType)
    , ctrlOutputs :: [(String, String)]   -- (fieldName, haskellType)
    } deriving (Show, Eq)

data MqttConfig = MqttConfig
    { mqttBroker :: String
    , mqttPort   :: Int
    , mqttWsPort :: Int
    } deriving (Show, Eq)

defaultMqttConfig :: MqttConfig
defaultMqttConfig = MqttConfig
    { mqttBroker = "localhost"
    , mqttPort   = 1883
    , mqttWsPort = 9001
    }

-- ─────────────────────────────────────────────────────────────── Helpers ────

parseYamlType :: String -> String
parseYamlType s = case map toLower (trimStr s) of
    "double"  -> "Double"
    "integer" -> "Integer"
    "int"     -> "Integer"
    "string"  -> "String"
    "bool"    -> "Bool"
    "boolean" -> "Bool"
    _         -> "String"

defaultForHaskellType :: String -> String
defaultForHaskellType t = case t of
    "Double"  -> "0.0"
    "Integer" -> "0"
    "Bool"    -> "False"
    _         -> "\"\""

parseFieldPairs :: Aeson.Value -> [(String, String)]
parseFieldPairs (Aeson.Array arr) = concatMap parseOne (V.toList arr)
  where
    parseOne (Aeson.Object km) =
        [ (K.toString k, parseYamlType (T.unpack v))
        | (k, Aeson.String v) <- KM.toList km ]
    parseOne _ = []
parseFieldPairs _ = []

-- ─────────────────────────────────────────────────────────── YAML Parsing ───

parseControllerDefs :: Aeson.Value -> [ControllerDef]
parseControllerDefs (Aeson.Object top) =
    case KM.lookup "controllers" top of
        Just (Aeson.Array arr) -> concatMap parseCtrl (V.toList arr)
        _                      -> []
  where
    parseCtrl (Aeson.Object obj) =
        case KM.lookup "name" obj of
            Just (Aeson.String n) ->
                [ ControllerDef
                    { ctrlName    = T.unpack n
                    , ctrlInputs  = maybe [] parseFieldPairs (KM.lookup "inputs"  obj)
                    , ctrlOutputs = maybe [] parseFieldPairs (KM.lookup "outputs" obj)
                    } ]
            _ -> []
    parseCtrl _ = []
parseControllerDefs _ = []

parseMqttConfig :: Aeson.Value -> MqttConfig
parseMqttConfig (Aeson.Object top) =
    case KM.lookup "mqtt" top of
        Just (Aeson.Object mq) -> MqttConfig
            { mqttBroker = case KM.lookup "broker" mq of
                Just (Aeson.String s) -> T.unpack s
                _                     -> mqttBroker defaultMqttConfig
            , mqttPort = case KM.lookup "port" mq of
                Just (Aeson.Number n) -> round n
                _                     -> mqttPort defaultMqttConfig
            , mqttWsPort = case KM.lookup "ws_port" mq of
                Just (Aeson.Number n) -> round n
                _                     -> mqttWsPort defaultMqttConfig
            }
        _ -> defaultMqttConfig
parseMqttConfig _ = defaultMqttConfig

loadYaml :: IO (Maybe Aeson.Value)
loadYaml = do
    let cfgFile = "config/configuration.yml"
    exists <- doesFileExist cfgFile
    if not exists
        then do
            putStrLn $ "  WARNING: " ++ cfgFile ++ " not found."
            return Nothing
        else do
            content <- BS8.readFile cfgFile
            case Yaml.decodeEither' content :: Either Yaml.ParseException Aeson.Value of
                Left err  -> do
                    putStrLn $ "  WARNING: YAML parse error: " ++ show err
                    return Nothing
                Right val -> return (Just val)

readControllerDefs :: IO (Maybe [ControllerDef])
readControllerDefs = fmap (fmap parseControllerDefs) loadYaml

readMqttConfig :: IO MqttConfig
readMqttConfig = fmap (maybe defaultMqttConfig parseMqttConfig) loadYaml
