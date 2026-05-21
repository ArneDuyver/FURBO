{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ImportQualifiedPost #-}

module OutputBuilder
    ( buildOutputState
    ) where

import Data.Aeson    qualified as Aeson
import Data.List     (intercalate)
import System.FilePath  ((</>))
import Text.Mustache    qualified as Mustache

import Common       (capitalize, renderTemplate, templateDir)
import ConfigParser (ControllerDef (..), defaultForHaskellType)

controllersDir :: FilePath
controllersDir = "FurboRunner/src/Controllers"

genOutputBlock :: ControllerDef -> String
genOutputBlock ctrl =
    let cn             = capitalize (ctrlName ctrl)
        fields         = ctrlOutputs ctrl
        fmtField (n, t) = n ++ " :: " ++ t
        fmtDef   (n, t) = n ++ " = "  ++ defaultForHaskellType t
        fieldStr   = intercalate "\n  , " (map fmtField fields)
        defaultStr = intercalate "\n  , " (map fmtDef   fields)
    in  unlines
            [ "-- | " ++ cn ++ " output."
            , "data " ++ cn ++ "Output = " ++ cn ++ "Output"
            , "  { " ++ fieldStr
            , "  } deriving (Show, Generic)"
            , ""
            , "instance ToJSON " ++ cn ++ "Output"
            , ""
            , "default" ++ cn ++ "Output :: " ++ cn ++ "Output"
            , "default" ++ cn ++ "Output = " ++ cn ++ "Output"
            , "  { " ++ defaultStr
            , "  }"
            , ""
            ]

buildOutputState :: [ControllerDef] -> IO ()
buildOutputState ctrls = do
    let withOutputs = filter (not . null . ctrlOutputs) ctrls
    if null withOutputs
        then putStrLn "  No output controllers — skipping OutputState.hs."
        else do
            eTemplate <- Mustache.automaticCompile [templateDir] "outputstate.mustache"
            case eTemplate of
                Left  err  -> putStrLn $ "  Template error: " ++ show err
                Right tmpl -> do
                    let perCtrlExports ctrl' =
                            let cn = capitalize (ctrlName ctrl')
                            in  [cn ++ "Output (..)", "default" ++ cn ++ "Output"]
                        perCtrlField ctrl' =
                            let cn = capitalize (ctrlName ctrl')
                                n  = ctrlName ctrl'
                            in  n ++ " :: " ++ cn ++ "Output"
                        outputTypeExports = intercalate "\n  , " (concatMap perCtrlExports withOutputs)
                        outputDataFields  = intercalate "\n  , " (map perCtrlField withOutputs)
                        outputDataTypes   = concatMap genOutputBlock withOutputs
                        ctx = Aeson.object
                                  [ "outputTypeExports" Aeson..= outputTypeExports
                                  , "outputDataTypes"   Aeson..= outputDataTypes
                                  , "outputDataFields"  Aeson..= outputDataFields
                                  ]
                        fileName = controllersDir </> "OutputState.hs"
                    writeFile fileName (renderTemplate tmpl ctx)
                    putStrLn $ "  Wrote: " ++ fileName
