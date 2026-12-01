module Checks (runChecks) where

import Control.Monad (unless)
import Data.List (sort)
import MusicLab
import qualified MusicGraph as G
import MathChecks (mathChecks)
import qualified Sound.Tidal.Context as T
import System.Exit (exitFailure)

eventCount :: Music -> Int
eventCount music = length (T.queryArc (toTidal music) (T.Arc 0 1))

-- Normalize ordering before comparing event time/value signatures.
sameEvents :: Music -> Music -> Bool
sameEvents left right = signature left == signature right
  where
    signature music = sort
      [ (show (T.whole event), show (T.part event), show (T.value event))
      | event <- T.queryArc (toTidal music) (T.Arc 0 1)
      ]

onsets :: Music -> [Rational]
onsets music = sort
  [ T.start (T.part event)
  | event <- T.queryArc (toTidal music) (T.Arc 0 1)
  ]

runChecks :: IO ()
runChecks = do
  let checks =
        [ ("base has two events", eventCount base == 2)
        , ("doubling the rate gives four events", eventCount fasterBase == 4)
        , ("base timing is beat one and three", onsets base == [0, 1/2])
        , ("faster timing is every quarter cycle", onsets fasterBase == [0, 1/4, 1/2, 3/4])
        , ("reverse reflects event intervals", onsets (backwards base) == [1/4, 3/4])
        , ("layering preserves both branches", eventCount reused == 6)
        , ("reuse leaves the base unchanged", eventCount base == 2 && base == Sample "bd ~ sn ~")
        , ("reversing twice preserves events", sameEvents (backwards (backwards base)) base)
        , ("fold order is right to left", folded == faster 2 (backwards base))
        , ("fold preserves intended event semantics", sameEvents folded (faster 2 (backwards base)))
        , ("an empty fold is identity", applyTransforms [] base == base)
        , ("recursive hats have sixteen events", eventCount recursive == 16)
        , ("recursion terminates at zero", repeatTransform 0 backwards base == base)
        , ("negative recursion bound terminates", repeatTransform (-1) backwards base == base)
        , ("mutual recursion expands as expected", mutual == faster 2 (backwards (faster 2 base)))
        , ("mutual recursion has eight events", eventCount mutual == 8)
        , ("both mutually recursive functions terminate", alternateA 0 base == base && alternateB 0 base == base)
        , ("an empty layer is silent", eventCount (layer []) == 0)
        , ("reuse graph shares its source", length (G.graphNodes (G.buildGraph reused)) == 4)
        , ("reuse graph keeps both branches", length (G.graphEdges (G.buildGraph reused)) == 4)
        , ("duplicate layer inputs retain two edges", length (G.graphEdges (G.buildGraph (layer [base, base]))) == 3)
        , ("sharing does not collapse simultaneous sounds", eventCount (layer [base, base]) == 4)
        , ("recursive graph is a finite expansion", length (G.graphNodes (G.buildGraph recursive)) == 4)
        , ("mutual recursion graph has all transformations", length (G.graphNodes (G.buildGraph mutual)) == 5)
        , ("JSON strings escape newlines", G.jsonString "a\nb" == "\"a\\nb\"")
        ] ++ mathChecks
  mapM_ (\(label, passed) -> putStrLn ((if passed then "PASS " else "FAIL ") ++ label)) checks
  unless (all snd checks) exitFailure
  putStrLn "All pattern checks passed. Audio output has not been tested by these checks."
