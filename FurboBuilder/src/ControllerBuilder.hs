{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ImportQualifiedPost #-}

module ControllerBuilder
    ( buildControllers
    ) where

import Data.Aeson    qualified as Aeson
import Data.List     (intercalate)
import System.Directory (doesFileExist)
import System.FilePath  ((</>))
import Text.Mustache    qualified as Mustache

import Common       (capitalize, renderTemplate, templateDir)
import ConfigParser (ControllerDef (..), defaultForHaskellType)

controllersDir :: FilePath
controllersDir = "FurboRunner/src/Controllers"

writeControllerFile :: ControllerDef -> IO ()
writeControllerFile ctrl = do
    let nameCap  = capitalize (ctrlName ctrl)
        fileName = controllersDir </> nameCap ++ ".hs"
    exists <- doesFileExist fileName
    if exists
        then putStrLn $ "  Skipped (exists): " ++ fileName
        else do
            eTemplate <- Mustache.automaticCompile [templateDir] "controller.mustache"
            case eTemplate of
                Left  err  -> putStrLn $ "  Template error: " ++ show err
                Right tmpl -> do
                    let fields        = ctrlInputs ctrl
                        fmtField (n, t) = n ++ " :: " ++ t
                        fmtDef   (n, t) = n ++ " = "  ++ defaultForHaskellType t
                        inputFields   = intercalate "\n  , " (map fmtField fields)
                        inputDefaults = intercalate "\n  , " (map fmtDef   fields)
                        ctx = Aeson.object
                                  [ "controllerName"    Aeson..= ctrlName ctrl
                                  , "controllerNameCap" Aeson..= nameCap
                                  , "inputFields"       Aeson..= inputFields
                                  , "inputDefaults"     Aeson..= inputDefaults
                                  ]
                    writeFile fileName (renderTemplate tmpl ctx)
                    putStrLn $ "  Wrote: " ++ fileName

buildControllers :: [ControllerDef] -> IO ()
buildControllers = mapM_ writeControllerFile
