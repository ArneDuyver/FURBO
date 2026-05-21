{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ImportQualifiedPost #-}

module CabalBuilder
    ( buildCabalFile
    ) where

import Data.Aeson    qualified as Aeson
import Text.Mustache qualified as Mustache

import Common       (capitalize, renderTemplate, templateDir)
import ConfigParser (ControllerDef (..))
import XmlParser    (State (..))

buildCabalFile :: [State] -> [ControllerDef] -> IO ()
buildCabalFile states ctrls = do
    eTemplate <- Mustache.automaticCompile [templateDir] "furborunner-cabal.mustache"
    case eTemplate of
        Left  err  -> putStrLn $ "  Template error: " ++ show err
        Right tmpl -> do
            let controllerModules =
                    concatMap (\c -> "                    , Controllers." ++ capitalize (ctrlName c) ++ "\n") ctrls
                stateModules =
                    concatMap (\s -> "                    , States." ++ capitalize (name s) ++ "State\n") states
                ctx = Aeson.object
                          [ "controllerModules" Aeson..= controllerModules
                          , "stateModules"      Aeson..= stateModules
                          ]
                fileName = "FurboRunner/furborunner.cabal"
            writeFile fileName (renderTemplate tmpl ctx)
            putStrLn $ "  Wrote: " ++ fileName
