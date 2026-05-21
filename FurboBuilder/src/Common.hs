{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ImportQualifiedPost #-}

module Common
    ( capitalize
    , lowercaseFirst
    , renderTemplate
    , templateDir
    ) where

import Data.Aeson    qualified as Aeson
import Data.Char     (toLower, toUpper)
import Data.Text     qualified as T
import Text.Mustache qualified as Mustache

capitalize :: String -> String
capitalize []     = []
capitalize (c:cs) = toUpper c : cs

lowercaseFirst :: String -> String
lowercaseFirst []     = []
lowercaseFirst (c:cs) = toLower c : cs

templateDir :: FilePath
templateDir = "./FurboBuilder/templates"

renderTemplate :: Mustache.Template -> Aeson.Value -> String
renderTemplate tmpl ctx =
    T.unpack
    . T.replace "&quot;" "\""
    . T.replace "&gt;"   ">"
    . T.replace "&lt;"   "<"
    . T.replace "&#39;"  "'"
    $ Mustache.substitute tmpl ctx
