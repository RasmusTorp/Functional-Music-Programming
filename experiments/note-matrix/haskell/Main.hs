module Main where
import MatrixMusic
import System.Environment (getArgs)
import System.Exit (die)
main :: IO ()
main = do
 args <- getArgs
 case parseConfig args of
  Left message -> die message
  Right cfg -> putStrLn (modelJson (buildModel cfg))
