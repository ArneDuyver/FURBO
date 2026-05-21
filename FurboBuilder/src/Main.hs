{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ImportQualifiedPost #-}

module Main where

import System.Exit (exitFailure)
import System.IO   (BufferMode (..), IOMode (..), hGetContents,
                    hSetBuffering, hSetEncoding, openFile, stderr, stdout, utf8)

import FurboBuilder qualified as FB

main :: IO ()
main = do
    hSetEncoding stdout utf8
    hSetEncoding stderr utf8
    hSetBuffering stdout LineBuffering
    hSetBuffering stderr LineBuffering
    putStrLn "FurboBuilder: reading config/fsm.xml ..."
    h <- openFile "./config/fsm.xml" ReadMode
    hSetEncoding h utf8
    content <- hGetContents h
    let states = FB.parseXml content
    if null states
        then do
            putStrLn "FurboBuilder: ERROR - no states found in config/fsm.xml"
            exitFailure
        else FB.run states
