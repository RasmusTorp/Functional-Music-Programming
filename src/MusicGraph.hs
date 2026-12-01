module MusicGraph
  ( Graph(..), GraphNode(..), GraphEdge(..), buildGraph
  , demosJson, jsonString
  ) where

import Data.Char (ord)
import Data.List (intercalate, nub)
import qualified Data.Map.Strict as Map
import Data.Ratio (numerator, denominator)
import MusicLab
import Numeric (showHex)
import qualified Sound.Tidal.Context as T

data GraphNode = GraphNode
  { nodeId :: String, nodeMusic :: Music, nodeIsOutput :: Bool
  } deriving (Eq, Show)

data GraphEdge = GraphEdge
  { edgeId :: String, edgeFrom :: String, edgeTo :: String
  } deriving (Eq, Show)

data Graph = Graph
  { graphNodes :: [GraphNode], graphEdges :: [GraphEdge], graphRoot :: String
  } deriving (Eq, Show)

children :: Music -> [Music]
children (Sample _) = []
children (Faster _ music) = [music]
children (Backwards music) = [music]
children (Layer music) = music

-- Structural sharing: equal expressions share a node. This does not claim
-- to recover Haskell pointer identity or original variable names.
buildGraph :: Music -> Graph
buildGraph expression = Graph (nodes ++ [output]) (edges ++ [outputEdge]) "output"
  where
    collect music = concatMap collect (children music) ++ [music]
    expressions = nub (collect expression)
    identified = zip expressions ["n" ++ show i | i <- [0 :: Int ..]]
    ident music = case lookup music identified of
      Just key -> key
      Nothing -> error "buildGraph: internal expression missing"
    nodes = [GraphNode key music False | (music, key) <- identified]
    edges =
      [ GraphEdge (parent ++ "-in" ++ show index) (ident child) parent
      | (music, parent) <- identified
      , (index, child) <- zip [0 :: Int ..] (children music)
      ]
    output = GraphNode "output" expression True
    outputEdge = GraphEdge "output-in0" (ident expression) "output"

jsonString :: String -> String
jsonString value = "\"" ++ concatMap escape value ++ "\""
  where
    escape '"' = "\\\""
    escape '\\' = "\\\\"
    escape '\n' = "\\n"
    escape '\r' = "\\r"
    escape '\t' = "\\t"
    escape char
      | ord char < 32 = let hex = showHex (ord char) "" in "\\u" ++ replicate (4 - length hex) '0' ++ hex
      | otherwise = [char]

object :: [(String, String)] -> String
object fields = "{" ++ intercalate "," [jsonString key ++ ":" ++ value | (key, value) <- fields] ++ "}"

array :: [String] -> String
array values = "[" ++ intercalate "," values ++ "]"

rationalText :: Rational -> String
rationalText value
  | denominator value == 1 = show (numerator value)
  | otherwise = show (numerator value) ++ "/" ++ show (denominator value)

expressionText :: Music -> String
expressionText (Sample notation) = "Sample " ++ show notation
expressionText (Faster factor music) = "faster " ++ rationalText factor ++ " (" ++ expressionText music ++ ")"
expressionText (Backwards music) = "backwards (" ++ expressionText music ++ ")"
expressionText (Layer music) = "layer [" ++ intercalate ", " (map expressionText music) ++ "]"

nodeKind :: GraphNode -> String
nodeKind node | nodeIsOutput node = "output"
nodeKind (GraphNode _ (Sample _) _) = "source"
nodeKind (GraphNode _ (Faster _ _) _) = "faster"
nodeKind (GraphNode _ (Backwards _) _) = "reverse"
nodeKind (GraphNode _ (Layer _) _) = "layer"

nodeLabel :: GraphNode -> String
nodeLabel node | nodeIsOutput node = "Output"
nodeLabel (GraphNode _ (Sample notation) _) = notation
nodeLabel (GraphNode _ (Faster factor _) _) = "faster " ++ rationalText factor
nodeLabel (GraphNode _ (Backwards _) _) = "backwards"
nodeLabel (GraphNode _ (Layer music) _) = "layer " ++ show (length music)

nodeDetail :: GraphNode -> String
nodeDetail node | nodeIsOutput node = "Final pattern sent to SuperDirt"
nodeDetail (GraphNode _ (Sample _) _) = "Create a repeating sample pattern"
nodeDetail (GraphNode _ (Faster factor _) _) = "Multiply event rate by " ++ rationalText factor
nodeDetail (GraphNode _ (Backwards _) _) = "Reflect event intervals within each cycle"
nodeDetail (GraphNode _ (Layer _) _) = "Play the input patterns together"

eventsJson :: Music -> String
eventsJson music = array
  [ object
      [ ("start", number (T.start (T.part event)))
      , ("end", number (T.stop (T.part event)))
      , ("sample", jsonString (sampleName event))
      ]
  | event <- T.queryArc (toTidal music) (T.Arc 0 1)
  ]
  where
    number time = show (fromRational time :: Double)
    sampleName event = case Map.lookup "s" (T.value event) of
      Just (T.VS sample) -> sample
      Just value -> show value
      Nothing -> "event"

graphJson :: Graph -> String
graphJson graph = object
  [ ("root", jsonString (graphRoot graph))
  , ("nodes", array (map nodeJson (graphNodes graph)))
  , ("edges", array (map edgeJson (graphEdges graph)))
  ]
  where
    nodeJson node = object
      [ ("id", jsonString (nodeId node))
      , ("kind", jsonString (nodeKind node))
      , ("label", jsonString (nodeLabel node))
      , ("detail", jsonString (nodeDetail node))
      , ("expression", jsonString (expressionText (nodeMusic node)))
      , ("events", eventsJson (nodeMusic node))
      ]
    edgeJson edge = object
      [ ("id", jsonString (edgeId edge))
      , ("from", jsonString (edgeFrom edge))
      , ("to", jsonString (edgeTo edge))
      ]

-- Presentation metadata only; structure and events are always interpreted
-- from the same demos used by the command-line music player.
metadata :: String -> (String, String, String, String)
metadata "1" = ("The original rhythm", "A pattern is a value", "A kick and a snare, separated by rests. This is the source used by the transformations.", "base = Sample \"bd ~ sn ~\"")
metadata "2" = ("Double the rhythm", "Function application", "Pass the original pattern through faster 2. The original stays unchanged.", "fasterBase = faster 2 base")
metadata "3" = ("One source, two paths", "Immutable reuse", "The same rhythm feeds the output directly and through faster 2. Both branches meet at layer.", "reused = layer [base, faster 2 base]")
metadata "4" = ("Compose transformations", "A fold over functions", "foldr composes the supplied functions right to left: reverse the rhythm, then double its rate.", "folded = applyTransforms [faster 2, backwards] base")
metadata "5" = ("Build through recursion", "Higher-order recursion", "repeatTransform accepts a function and applies it twice. The finite expansion has two faster nodes.", "recursive = repeatTransform 2 (faster 2) hats")
metadata _ = ("Two functions calling", "Bounded mutual recursion", "alternateA calls alternateB and back again, reducing a bound. The graph shows the expanded result, not a feedback loop.", "mutual = alternateA 3 base")

demosJson :: String
demosJson = object
  [ ("schemaVersion", "1")
  , ("cps", "0.5")
  , ("sharing", jsonString "Equal expressions share a node; variable names and pointer identity are not recovered.")
  , ("activity", jsonString "Each timeline is that node's output in cycle [0,1). Animation illustrates event activity, not Haskell evaluation or event provenance.")
  , ("demos", array
      [ let (title, concept, description, code) = metadata key in object
          [ ("id", jsonString key)
          , ("title", jsonString title)
          , ("concept", jsonString concept)
          , ("description", jsonString description)
          , ("code", jsonString code)
          , ("graph", graphJson (buildGraph music))
          ]
      | (key, _, music) <- demos
      ])
  ]
