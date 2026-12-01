module MatrixMusic where

import Data.Char (ord)
import Data.List (intercalate, nub, sort, sortOn)
import Data.Maybe (fromJust, isJust)
import Data.Ratio ((%))
import Numeric (showHex)
import qualified Sound.Tidal.Context as T
import qualified System.Random as R
import Text.Read (readMaybe)

data Event = Event { pitch :: Maybe Int, beats :: Rational } deriving (Eq,Show)
data Config = Config
  { sourceId :: String, stateMode :: String, seed :: Int, limit :: Int
  , transposeBy :: Int, customWeights :: Maybe [[Double]]
  } deriving (Eq,Show)
data Model = Model
  { config :: Config, reference :: [Event], labels :: [String], nodeEvents :: [Event]
  , weights :: [[Double]], probabilities :: [[Double]], path :: [Int], generated :: [Event]
  } deriving (Eq,Show)

sourceIds :: [String]
sourceIds = ["jingle","fibonacci","lucas","modular","euclid"]

-- A simplified, familiar four-bar chorus opening, arranged in C major.
-- J. Pierpont, 1857; historical score: https://www.loc.gov/item/2023812429/
jingle :: [Event]
jingle = zipWith (\p d -> Event (Just p) d)
  [64,64,64,64,64,64,64,67,60,62,64] [1,1,2,1,1,2,1,1,3%2,1%2,4]

fibs, lucas, modular :: [Integer]
fibs = 0 : 1 : zipWith (+) fibs (tail fibs)
lucas = 2 : 1 : zipWith (+) lucas (tail lucas)
modular = iterate (\x -> mod (5*x+1) 16) 0

scalePitch :: Integer -> Int
scalePitch value = 60 + [0,2,4,5,7,9,11] !! fromInteger (mod value 7)

sourceEvents :: String -> [Event]
sourceEvents "jingle" = jingle
sourceEvents "fibonacci" = map (\x -> Event (Just (scalePitch x)) (1%2)) (take 16 fibs)
sourceEvents "lucas" = map (\x -> Event (Just (scalePitch x)) (1%2)) (take 16 lucas)
sourceEvents "modular" = map (\x -> Event (Just (scalePitch x)) (1%2)) (take 16 modular)
sourceEvents "euclid" =
  [Event (if mod (i*5) 16 < 5 then Just (scalePitch (fibs !! i)) else Nothing) (1%4) | i <- [0..15]]
sourceEvents _ = []

sourceTitle :: String -> String
sourceTitle "jingle" = "Jingle Bells: chorus opening"
sourceTitle "fibonacci" = "Fibonacci in C major"
sourceTitle "lucas" = "Lucas in C major"
sourceTitle "modular" = "Modular recurrence"
sourceTitle _ = "Fibonacci x Euclidean rhythm"

sourceFormula :: String -> String
sourceFormula "jingle" = "E E E | E E E | E G C D | E"
sourceFormula "fibonacci" = "F(0)=0; F(1)=1; F(n+2)=F(n+1)+F(n)"
sourceFormula "lucas" = "L(0)=2; L(1)=1; L(n+2)=L(n+1)+L(n)"
sourceFormula "modular" = "x(0)=0; x(n+1)=(5x(n)+1) mod 16"
sourceFormula _ = "Pitch: Fibonacci mod 7; hits: (5i mod 16) < 5"

name :: Maybe Int -> String
name Nothing = "Rest"
name (Just p) = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"] !! mod p 12 ++ show (div p 12 - 1)

chunks :: Int -> [a] -> [[a]]
chunks _ [] = []
chunks n values = take n values : chunks n (drop n values)

splitComma :: String -> [String]
splitComma "" = []
splitComma text = let (first,rest) = break (==',') text in first : case rest of [] -> []; _:more -> splitComma more

parseConfig :: [String] -> Either String Config
parseConfig [source,mode,seedText,limitText,transposeText,matrixText] = do
  seedValue <- maybe (Left "Seed must be an integer.") Right (readMaybe seedText)
  count <- maybe (Left "Note limit must be an integer.") Right (readMaybe limitText)
  shift <- maybe (Left "Transpose must be an integer.") Right (readMaybe transposeText)
  if not (elem source sourceIds) then Left "Unknown mathematical source." else pure ()
  if not (elem mode ["position","pitch"]) then Left "Choose score positions or pitch states." else pure ()
  if seedValue < 0 || seedValue > 2147483647 then Left "Seed must be between 0 and 2147483647." else pure ()
  if count < 0 || count > 128 then Left "Limit must be 1-128 (or 0 for the source length)." else pure ()
  if shift < -12 || shift > 12 then Left "Transpose must be within one octave." else pure ()
  let events = sourceEvents source
      n = if mode == "position" then length events else length (nub (map pitch events))
  matrix <- if matrixText == "-" then Right Nothing else do
    values <- maybe (Left "Matrix weights must be finite numbers.") Right (traverse readMaybe (splitComma matrixText))
    if length values /= n*n then Left "Matrix dimensions do not match the states." else pure ()
    if any (\v -> isNaN v || isInfinite v || v < 0 || v > 1000) values
      then Left "Each weight must be finite and between 0 and 1000."
      else Right (Just (chunks n values))
  pure (Config source mode seedValue (if count == 0 then length events else count) shift matrix)
parseConfig _ = Left "Expected SOURCE MODE SEED LIMIT TRANSPOSE MATRIX_CSV (use - for learned weights)."

normalize :: [Double] -> [Double]
normalize row | sum row <= 0 = replicate (length row) 0
              | otherwise = map (/sum row) row

-- Zero-weight edges never enter the selection list. The final edge handles
-- the random generator's inclusive upper boundary, not missing row mass.
choose :: Double -> [(Int,Double)] -> Int
choose _ [] = error "choose: empty positive edge list"
choose _ [(node,_)] = node
choose value ((node,w):more) | value < w = node
                           | otherwise = choose (value-w) more

walk :: Int -> [[Double]] -> Int -> R.StdGen -> [Int]
walk remaining matrix current rng
  | remaining <= 0 = []
  | otherwise = current : if remaining == 1 || null edges then [] else walk (remaining-1) matrix next rng'
  where
    edges = filter ((>0) . snd) (zip [0..] (matrix !! current))
    (value,rng') = R.randomR (0,sum (map snd edges)) rng
    next = choose value edges

buildModel :: Config -> Model
buildModel cfg = Model cfg original nodeLabels nodes matrix (map normalize matrix) route notes
  where
    original = sourceEvents (sourceId cfg)
    states = sort (nub (map pitch original))
    stateIndex p = fromJust (lookup p (zip states [0..]))
    originalRoute = if stateMode cfg == "position" then [0..length original-1] else map (stateIndex . pitch) original
    nodes = if stateMode cfg == "position" then original else [Event p 1 | p <- states]
    nodeLabels = [if stateMode cfg == "position" then show (i+1) ++ " " ++ name (pitch event) else name (pitch event) | (i,event) <- zip [0::Int ..] nodes]
    size = length nodes
    pairs = zip originalRoute (drop 1 originalRoute)
    learned = [[fromIntegral (length (filter (==(i,j)) pairs)) | j <- [0..size-1]] | i <- [0..size-1]]
    matrix = maybe learned id (customWeights cfg)
    route = walk (limit cfg) matrix (head originalRoute) (R.mkStdGen (seed cfg))
    notes = [Event (fmap (+transposeBy cfg) (pitch (nodes !! node)))
               (if stateMode cfg == "position" then beats (nodes !! node) else beats (original !! mod i (length original)))
            | (i,node) <- zip [0..] route]

toTidal :: [Event] -> T.ControlPattern
toTidal events = T.slow (pure (sum (map beats events) / 4))
  (T.timeCat [(beats event, maybe T.silence tone (pitch event)) | event <- events])
  where tone p = T.midinote (pure (fromIntegral p)) T.# T.sound (pure "superpiano") T.# T.legato (pure 0.82)

jsonString :: String -> String
jsonString value = "\"" ++ concatMap escape value ++ "\""
  where
    escape '"' = "\\\""; escape '\\' = "\\\\"; escape '\n' = "\\n"; escape '\r' = "\\r"; escape '\t' = "\\t"
    escape c | ord c < 32 = let h=showHex (ord c) "" in "\\u" ++ replicate (4-length h) '0' ++ h
             | otherwise = [c]
object :: [(String,String)] -> String
object fields = "{" ++ intercalate "," [jsonString k ++ ":" ++ v | (k,v)<-fields] ++ "}"
array :: [String] -> String
array values = "[" ++ intercalate "," values ++ "]"
num :: Rational -> String
num value = show (fromRational value :: Double)
maybeInt :: Maybe Int -> String
maybeInt = maybe "null" show

eventsJson :: [Event] -> String
eventsJson events = array [object
  [("index",show i),("pitch",maybeInt (pitch e)),("name",jsonString (name (pitch e)))
  ,("start",num start),("duration",num (beats e))] | (i,start,e)<-zip3 [0::Int ..] (scanl (+) 0 (map beats events)) events]

modelJson :: Model -> String
modelJson m = object
  [("source",jsonString (sourceId cfg)),("title",jsonString (sourceTitle (sourceId cfg)))
  ,("formula",jsonString (sourceFormula (sourceId cfg))),("mode",jsonString (stateMode cfg))
  ,("seed",show (seed cfg)),("limit",show (limit cfg)),("transpose",show (transposeBy cfg))
  ,("nodes",array [object
      [("id",show i),("label",jsonString (if stateMode cfg=="position" then show (i+1) ++ " " ++ name shifted else name shifted)),("pitch",maybeInt shifted),("name",jsonString (name shifted))
      ,("duration",if stateMode cfg=="position" then num (beats event) else "null")]
      | (i,label,event)<-zip3 [0::Int ..] (labels m) (nodeEvents m),let shifted=fmap (+transposeBy cfg) (pitch event)])
  ,("weights",array (map (array . map show) (weights m)))
  ,("probabilities",array (map (array . map show) (probabilities m)))
  ,("path",array (map show (path m))),("reference",eventsJson (reference m)),("generated",eventsJson (generated m))
  ,("referenceBeats",num (sum (map beats (reference m)))),("generatedBeats",num (sum (map beats (generated m))))
  ,("matches",show (length [() | (a,b)<-zip (reference m) (generated m),pitch a==pitch b]))
  ,("comparisonLength",show (length (reference m)))
  ,("stopReason",jsonString (if length (path m)<limit cfg then "terminal state" else "event limit"))
  ]
  where cfg=config m
