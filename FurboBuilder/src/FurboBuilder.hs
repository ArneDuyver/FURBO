{-# LANGUAGE OverloadedStrings #-}

-- | FurboBuilder — top-level orchestrator.
--
-- Re-exports 'State' and 'parseXml' so Main.hs needs only one import.
-- Delegates each generation phase to its own sub-module.
module FurboBuilder
    ( State (..)
    , parseXml
    , run
    ) where

import Data.List  (intercalate)
import Data.Maybe (fromMaybe)

import XmlParser         (State (..), parseXml)   -- re-export
import ConfigParser      (ControllerDef (..), readControllerDefs)
import CabalBuilder      (buildCabalFile)
import ControllerBuilder (buildControllers)
import GraphBuilder      (buildFsmConfig)
import OutputBuilder     (buildOutputState)
import StateBuilder      (buildStates)

run :: [State] -> IO ()
run states = do
    putStrLn $ "FurboBuilder: " ++ show (length states) ++ " state(s): "
            ++ intercalate ", " (map name states)
    putStrLn ""

    -- Load controllers first — needed by both StateBuilder and ControllerBuilder.
    mControllers <- readControllerDefs
    let ctrls = fromMaybe [] mControllers

    putStrLn "-- States ---------------"
    buildStates states ctrls
    putStrLn ""

    putStrLn "-- Frontend -------------"
    putStrLn "Generating FSM config JSON ..."
    buildFsmConfig states
    putStrLn ""

    putStrLn "-- Controllers ----------"
    case mControllers of
        Nothing -> putStrLn "  WARNING: could not parse configuration.yml — skipping controller generation."
        Just c  -> do
            putStrLn $ "  Found " ++ show (length c) ++ " controller(s): "
                    ++ intercalate ", " (map ctrlName c)
            putStrLn "Generating controller files ..."
            buildControllers c
            putStrLn "Generating OutputState.hs ..."
            buildOutputState c
    putStrLn ""

    putStrLn "-- Cabal ----------------"
    putStrLn "Generating furborunner.cabal ..."
    buildCabalFile states ctrls
    putStrLn ""

    putStrLn "Done.  Run:  cabal build furborunner"
