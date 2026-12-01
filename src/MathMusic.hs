module MathMusic where

import Data.List (intercalate, nub, sortOn)
import qualified Data.Map.Strict as Map
import MusicGraph (jsonString)
import qualified Sound.Tidal.Context as T
import Text.Read (readMaybe)

-- Mathematical rules are sampled, then mapped into musical events.
-- Time is exact cycle time; pitch is a MIDI note number.
data MathConfig = MathConfig
  { sourceRule :: String, sampleCount :: Int, turns :: Int
  , transposeBy :: Int, reverseOn :: Bool, durationFactor :: Rational
  , harmonyBy :: Int
  } deriving (Eq, Show)

data MusicalNote = MusicalNote
  { noteStart :: Rational, noteDuration :: Rational, notePitch :: Int
  , noteVoice :: Int, sourceIndex :: Int
  } deriving (Eq, Show)

defaultMathConfig :: MathConfig
defaultMathConfig = MathConfig "sine" 8 1 7 False 1 0

parseMathArgs :: [String] -> Either String MathConfig
parseMathArgs [rule, countText, turnsText, transposeText, reverseText, factorText, harmonyText] =
  case (readMaybe countText, readMaybe turnsText, readMaybe transposeText,
        readMaybe reverseText, readMaybe factorText :: Maybe Double, readMaybe harmonyText) of
    (Just count, Just cycles, Just shift, Just reverseFlag, Just factor, Just harmony)
      | elem rule ["sine", "ramp", "recurrence"]
      , elem count [8, 16, 32]
      , elem cycles [1, 2, 3, 4]
      , shift >= -12 && shift <= 12
      , elem reverseFlag [0 :: Int, 1]
      , elem factor [0.5, 1, 2]
      , elem harmony [0, 7, 12] ->
          Right (MathConfig rule count cycles shift (reverseFlag == 1) (toRational factor) harmony)
    _ -> Left "Invalid musical experiment parameters."
parseMathArgs _ = Left "Expected: RULE SAMPLES TURNS TRANSPOSE REVERSE DURATION HARMONY"

-- An infinite lazy recurrence is bounded at the sampling boundary.
recurrenceValues :: [Int]
recurrenceValues = iterate (\x -> mod (5 * x + 1) 16) 0

ruleAt :: MathConfig -> Double -> Double
ruleAt config time
  | sourceRule config == "recurrence" =
      let index = min (sampleCount config - 1) (floor (time * fromIntegral (sampleCount config)))
      in fromIntegral (recurrenceValues !! max 0 index) / 7.5 - 1
  | sourceRule config == "ramp" =
      let phase = time * fromIntegral (turns config)
      in 2 * (phase - fromIntegral (floor phase :: Int)) - 1
  | otherwise = sin (2 * pi * fromIntegral (turns config) * time)

degreeFor :: Double -> Int
degreeFor value = max 0 (min 7 (floor (3.5 * (value + 1) + 0.5 + 1e-10)))

pitchForDegree :: Int -> Int
pitchForDegree degree = 60 + [0, 2, 4, 5, 7, 9, 11, 12] !! degree

originalNotes :: MathConfig -> [MusicalNote]
originalNotes config =
  [ MusicalNote (toRational index / count) (1 / count)
      (pitchForDegree (degreeFor value)) 0 index
  | index <- [0 .. sampleCount config - 1]
  , let value = ruleAt config (fromIntegral index / fromIntegral (sampleCount config))
  ]
  where count = fromIntegral (sampleCount config)

transposeNotes :: Int -> [MusicalNote] -> [MusicalNote]
transposeNotes shift = map (\note -> note {notePitch = notePitch note + shift})

phraseSpan :: [MusicalNote] -> Rational
phraseSpan notes = maximum (0 : [noteStart note + noteDuration note | note <- notes])

reverseNotes :: [MusicalNote] -> [MusicalNote]
reverseNotes notes = sortOn noteStart
  [note {noteStart = spanTime - noteStart note - noteDuration note} | note <- notes]
  where spanTime = phraseSpan notes

stretchNotes :: Rational -> [MusicalNote] -> [MusicalNote]
stretchNotes factor = map (\note -> note
  {noteStart = factor * noteStart note, noteDuration = factor * noteDuration note})

harmonizeNotes :: Int -> [MusicalNote] -> [MusicalNote]
harmonizeNotes interval notes
  | interval == 0 = notes
  | otherwise = notes ++ [note {notePitch = notePitch note + interval, noteVoice = 1} | note <- notes]

resultNotes :: MathConfig -> [MusicalNote]
resultNotes config = sortOn (\note -> (noteStart note, noteVoice note))
  (foldl (flip ($)) (originalNotes config)
    [ transposeNotes (transposeBy config)
    , if reverseOn config then reverseNotes else id
    , stretchNotes (durationFactor config)
    , harmonizeNotes (harmonyBy config)
    ])

pitchName :: Int -> String
pitchName pitch = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"] !! mod pitch 12
  ++ show (div pitch 12 - 1)

-- Consecutive notes in each voice define edges, including the loop closure.
-- This network is an inspectable representation, not a graph-walk editor.
transitions :: [MusicalNote] -> [((Int, Int), Int)]
transitions notes = Map.toList (Map.fromListWith (+)
  [ ((notePitch left, notePitch right), 1)
  | voice <- nub (map noteVoice notes)
  , let line = sortOn noteStart (filter ((== voice) . noteVoice) notes)
  , (left, right) <- zip line (drop 1 line ++ take 1 line)
  ])

object :: [(String, String)] -> String
object fields = "{" ++ intercalate "," [jsonString key ++ ":" ++ value | (key,value) <- fields] ++ "}"
array :: [String] -> String
array values = "[" ++ intercalate "," values ++ "]"
number :: Rational -> String
number value = show (fromRational value :: Double)

notesJson :: [MusicalNote] -> String
notesJson notes = object
  [ ("span", number (phraseSpan notes))
  , ("notes", array [object
      [ ("start", number (noteStart note)), ("duration", number (noteDuration note))
      , ("pitch", show (notePitch note)), ("name", jsonString (pitchName (notePitch note)))
      , ("voice", show (noteVoice note)), ("sourceIndex", show (sourceIndex note))
      ] | note <- notes])
  , ("network", object
      [ ("nodes", array [object
          [ ("pitch", show pitch), ("name", jsonString (pitchName pitch))
          , ("count", show (length (filter ((==pitch) . notePitch) notes))) ]
          | pitch <- nub (sortOn id (map notePitch notes))])
      , ("edges", array [object
          [("from",show left),("to",show right),("count",show count)]
          | ((left,right),count) <- transitions notes])
      ])
  ]

formula :: MathConfig -> String
formula config
  | sourceRule config == "recurrence" = "x(0) = 0; x(n+1) = (5x(n) + 1) mod 16"
  | sourceRule config == "ramp" = "f(t) = 2 fract(" ++ show (turns config) ++ "t) - 1"
  | otherwise = "f(t) = sin(2 pi " ++ show (turns config) ++ "t)"

configJson :: MathConfig -> String
configJson config = object
  [ ("source",jsonString (sourceRule config)), ("samples",show (sampleCount config))
  , ("turns",show (turns config)), ("transpose",show (transposeBy config))
  , ("reverse", if reverseOn config then "true" else "false")
  , ("stretch",number (durationFactor config)), ("harmony",show (harmonyBy config))
  ]

mathJson :: MathConfig -> String
mathJson config = object
  [ ("config",configJson config)
  , ("formula",jsonString (formula config))
  , ("mapping",jsonString "Map [-1,1] to degrees 0..7 of C major, then quantize to notes C4..C5. A curve shapes the melody; it is not an audio waveform.")
  , ("points",array [object [("t",show t),("value",show (ruleAt config t))]
      | index <- [0 :: Int .. 160], let t = fromIntegral index / 160])
  , ("samples",array [object
      [ ("index",show (sourceIndex note)), ("t",number (noteStart note))
      , ("value",show (ruleAt config (fromRational (noteStart note))))
      , ("pitch",show (notePitch note)), ("name",jsonString (pitchName (notePitch note)))
      ] | note <- originalNotes config])
  , ("original",notesJson (originalNotes config))
  , ("result",notesJson (resultNotes config))
  , ("pipeline",jsonString ("transpose " ++ show (transposeBy config)
      ++ " -> " ++ (if reverseOn config then "reverseTime" else "identity")
      ++ " -> stretch " ++ show (fromRational (durationFactor config) :: Double)
      ++ " -> harmony " ++ show (harmonyBy config)))
  , ("code",jsonString ("original = originalNotes config\nresult = foldl (flip ($)) original\n  [transposeNotes " ++ show (transposeBy config)
       ++ ", " ++ (if reverseOn config then "reverseNotes" else "id")
       ++ ", stretchNotes " ++ show (fromRational (durationFactor config) :: Double)
       ++ ", harmonizeNotes " ++ show (harmonyBy config) ++ "]"))
  ]

-- fastcat followed by slow preserves this model's evenly spaced voices.
mathPattern :: MathConfig -> Bool -> T.ControlPattern
mathPattern config useResult = T.slow (pure (phraseSpan notes)) (T.stack
  [ T.fastcat
      [ T.midinote (pure (fromIntegral (notePitch note)))
          T.# T.sound (pure "musicLabTone")
          T.# T.pan (pure (if voice == 0 then 0.4 else 0.6))
          T.# T.legato (pure 0.83)
      | note <- sortOn noteStart (filter ((==voice) . noteVoice) notes)]
  | voice <- nub (map noteVoice notes)])
  where notes = if useResult then resultNotes config else originalNotes config
