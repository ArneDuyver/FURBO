{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ImportQualifiedPost #-}

module GraphBuilder
    ( buildFsmConfig
    ) where

import Data.Aeson           qualified as Aeson
import Data.ByteString.Lazy qualified as BL

import Common    (capitalize)
import XmlParser (State (..))

buildFsmConfig :: [State] -> IO ()
buildFsmConfig [] = putStrLn "  No states — FSM config JSON not written."
buildFsmConfig states = do
    let toFn n     = capitalize n ++ "State"
        stateNames = map (toFn . name) states
        startName  = toFn (name (head states))
        assocs     = [ [toFn (name st), toFn t]
                     | st <- states
                     , t  <- transitions st
                     , not (null t)
                     ]
        allNames   = if "ErrorState" `elem` stateNames
                         then stateNames
                         else stateNames ++ ["ErrorState"]
        cfg = Aeson.object
                  [ "states"       Aeson..= allNames
                  , "associations" Aeson..= assocs
                  , "initialState" Aeson..= startName
                  ]
    BL.writeFile "config/fsm_config.json" (Aeson.encode cfg)
    putStrLn "  Wrote: config/fsm_config.json"
