{-# LANGUAGE OverloadedStrings #-}

module XmlParser
    ( State (..)
    , parseXml
    ) where

import Data.Char  (isSpace)
import Data.Maybe (fromMaybe, isJust)
import Text.XML.Light

data RawState = RawState
    { rawId   :: String
    , rawName :: String
    } deriving (Show, Eq)

data State = State
    { name        :: String
    , transitions :: [String]
    } deriving (Show, Eq)

data RawTransition = RawTransition
    { rawSourceId :: String
    , rawTargetId :: String
    } deriving (Show, Eq)

trimStr :: String -> String
trimStr = dropWhile isSpace . reverse . dropWhile isSpace . reverse

-- | Strip HTML tags such as <div>, </div> produced by draw.io.
stripHtmlTags :: String -> String
stripHtmlTags = trimStr . go False
  where
    go _     []          = []
    go False ('<' : rest) = go True  rest
    go True  ('>' : rest) = go False rest
    go True  (_   : rest) = go True  rest
    go False (c   : rest) = c : go False rest

universe :: Element -> [Element]
universe e = e : concatMap universe (elChildren e)

-- | Find the ID of the first (start) state via the draw.io initial arrow.
getStartStateId :: [Element] -> String
getStartStateId els =
    case filter hasValueAndTarget els of
        (el : _) -> fromMaybe "" (lookupAttr (unqual "target") (elAttribs el))
        []       -> ""
  where
    hasValueAndTarget el =
        isJust (lookupAttr (unqual "value")  (elAttribs el))
     && isJust (lookupAttr (unqual "target") (elAttribs el))

-- | Collect state nodes: non-empty "value" but no "target" attribute.
getStates :: [Element] -> [RawState]
getStates = foldr collect []
  where
    collect el acc =
        let mVal = lookupAttr (unqual "value") (elAttribs el)
            mTgt = lookupAttr (unqual "target") (elAttribs el)
        in case (mVal, mTgt) of
            (Just raw, Nothing) ->
                let stripped = stripHtmlTags raw
                in  if null stripped
                        then acc
                        else RawState
                                 { rawId   = fromMaybe "" (lookupAttr (unqual "id") (elAttribs el))
                                 , rawName = stripped
                                 } : acc
            _ -> acc

-- | Collect transition arrows: no "value", both "source" and "target".
getTransitions :: [Element] -> [RawTransition]
getTransitions = foldr collect []
  where
    collect el acc =
        let mVal = lookupAttr (unqual "value")  (elAttribs el)
            mSrc = lookupAttr (unqual "source")  (elAttribs el)
            mTgt = lookupAttr (unqual "target")  (elAttribs el)
        in case (mVal, mSrc, mTgt) of
            (Nothing, Just src, Just tgt) ->
                RawTransition { rawSourceId = src, rawTargetId = tgt } : acc
            _ -> acc

createStates :: String -> [RawState] -> [RawTransition] -> [State]
createStates startId rawStates rawTransitions =
    let idToName    = [(rawId rs, rawName rs) | rs <- rawStates]
        lookupName rid = fromMaybe "" (lookup rid idToName)
        mkState rs = State
            { name        = rawName rs
            , transitions = [ lookupName (rawTargetId t)
                            | t <- rawTransitions
                            , rawSourceId t == rawId rs
                            ]
            }
        (starts, rest) = span ((== startId) . rawId) rawStates
    in  case starts of
            (s : _) -> mkState s : map mkState rest
            []      -> map mkState rawStates

-- | Parse a draw.io XML file and return the ordered list of FSM states.
parseXml :: String -> [State]
parseXml content =
    case parseXMLDoc content of
        Nothing   -> []
        Just root ->
            let allElems  = universe root
                mxCells   = filter (\el -> qName (elName el) == "mxCell") allElems
                rawStates = getStates mxCells
                rawTrans  = getTransitions mxCells
                startId   = getStartStateId mxCells
            in  createStates startId rawStates rawTrans
