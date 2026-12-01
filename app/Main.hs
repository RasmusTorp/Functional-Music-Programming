{-# LANGUAGE OverloadedStrings #-}
module Main (main) where

import Checks (runChecks)
import Control.Exception (finally)
import Data.List (find)
import MusicLab
import MusicGraph (demosJson)
import qualified MathMusic as M
import qualified Sound.Tidal.Context as T
import System.Environment (getArgs)
import System.Exit (exitFailure)
import System.IO (BufferMode(LineBuffering), hSetBuffering, hFlush, isEOF, stdout)
import Text.Read (readMaybe)

main :: IO ()
main = do
  hSetBuffering stdout LineBuffering
  args <- getArgs
  case args of
    ["--check"] -> runChecks
    ["--explain"] -> mapM_ explain demos
    ["--graph-json"] -> putStrLn demosJson
    ["--math-json"] -> putStrLn (M.mathJson M.defaultMathConfig)
    ("--math-json":parameters) -> case M.parseMathArgs parameters of
      Right config -> putStrLn (M.mathJson config)
      Left problem -> putStrLn problem >> exitFailure
    ["--play"] -> play "127.0.0.1" 57120
    ["--play", host, portText] ->
      case readMaybe portText :: Maybe Int of
        Just port | not (null host) && port > 0 && port <= 65535 -> play host port
        _ -> putStrLn "Provide a host and a UDP port between 1 and 65535." >> exitFailure
    _ -> do
      putStrLn "Usage: cabal run music-lab -- --check | --explain | --graph-json | --math-json [PARAMETERS] | --play [HOST PORT]"
      exitFailure
  where
    explain (_, label, expression) = do
      putStrLn label
      print expression
      putStrLn ""

play :: String -> Int -> IO ()
play host port = do
  putStrLn "Start SuperDirt first. Stop any other Tidal session before this test."
  -- This test does not need an external OSC control listener.
  putStrLn ("Sending OSC to " ++ host ++ ":" ++ show port)
  let target = T.superdirtTarget {T.oAddress = host, T.oPort = port}
  stream <- T.startTidal target (T.defaultConfig {T.cCtrlListen = False})
  T.streamSetCPS stream (120 / 60 / 4)
  putStrLn "120 BPM, four beats per cycle. Select a demo to begin."
  mapM_ (\(key, label, _) -> putStrLn (key ++ ": " ++ label)) demos
  putStrLn "s: stop; q: stop and quit. Switching replaces the same playback slot."
  loop stream `finally` T.streamHush stream

loop :: T.Stream -> IO ()
loop stream = do
  putStr "> "
  hFlush stdout
  eof <- isEOF
  if eof then pure () else do
    command <- getLine
    case command of
      "clock" -> do
        cycleTime <- T.streamGetNow stream
        putStrLn ("@musiclab {\"cycle\":" ++ show (fromRational cycleTime :: Double) ++ "}")
        loop stream
      "q" -> pure ()
      "s" -> T.streamHush stream >> loop stream
      _ | take 5 command == "math " -> runMathCommand stream (drop 1 (words command)) >> loop stream
      _ -> case find (\(key, _, _) -> key == command) demos of
        Nothing -> putStrLn "Choose 1-6, s, or q." >> loop stream
        Just (key, label, expression) -> do
          -- Separate stereo placement helps demonstrate immutable reuse.
          let patternToPlay =
                if key == "3"
                then T.stack
                  [ toTidal base T.# T.pan 0.2
                  , toTidal fasterBase T.# T.pan 0.8
                  ]
                else toTidal expression
          T.streamReplace stream 1 (patternToPlay T.# T.gain 0.5)
          putStrLn label
          loop stream

runMathCommand :: T.Stream -> [String] -> IO ()
runMathCommand stream parameters =
  case reverse parameters of
    variant:reversedArgs | elem variant ["original", "result"] ->
      case M.parseMathArgs (reverse reversedArgs) of
        Left problem -> putStrLn problem
        Right config -> do
          T.streamResetCycles stream
          T.streamReplace stream 1 (M.mathPattern config (variant == "result") T.# T.gain 0.4)
          putStrLn ("Playing mathematical " ++ variant)
    _ -> putStrLn "Expected mathematical parameters followed by original or result."