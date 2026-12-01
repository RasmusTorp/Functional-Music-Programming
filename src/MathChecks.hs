module MathChecks (mathChecks) where

import Data.List (sort, sortOn)
import MathMusic
import qualified Sound.Tidal.Context as T

mathChecks :: [(String, Bool)]
mathChecks =
  [ ("math: sampling creates eight notes", length original == 8)
  , ("math: quantization stays in C major", all (\note -> elem (notePitch note) [60,62,64,65,67,69,71,72]) original)
  , ("math: original occupies exactly one cycle", phraseSpan original == 1)
  , ("math: exact sine crossings quantize deterministically", all ((==67) . notePitch) (originalNotes (defaultMathConfig {turns=4})))
  , ("math: transpose preserves times and durations", map timing shifted == map timing original)
  , ("math: transpose adds exactly seven semitones", map notePitch shifted == map ((+7) . notePitch) original)
  , ("math: reverse reflects event intervals", map noteStart reversed == map noteStart original)
  , ("math: reverse inverts source order", map sourceIndex reversed == reverse (map sourceIndex original))
  , ("math: reversing twice is identity", reverseNotes reversed == original)
  , ("math: stretching doubles the phrase duration", phraseSpan stretched == 2)
  , ("math: stretching preserves pitches", map notePitch stretched == map notePitch original)
  , ("math: harmony adds a second voice", length harmonized == 16 && length (filter ((==1) . noteVoice) harmonized) == 8)
  , ("math: harmony preserves the original voice", filter ((==0) . noteVoice) harmonized == original)
  , ("math: a fold applies the intended transformations", resultNotes config == expected)
  , ("math: recurrence is finite at the sampling boundary", length (originalNotes recurrenceConfig) == 32)
  , ("math: recurrence starts with the specified values", take 5 recurrenceValues == [0,1,6,15,12])
  , ("math: network accounts for every voice transition", sum (map snd (transitions harmonized)) == length harmonized)
  , ("math: network pitches come from the musical events", all (\((a,b),_) -> elem a pitches && elem b pitches) (transitions harmonized))
  , ("math: original Tidal event count matches the model", tidalCount config False == 8)
  , ("math: transformed Tidal event count matches the model", tidalCount config True == 16)
  , ("math: transformed Tidal onsets match the model", tidalStarts == sort (map noteStart expected))
  , ("math: invalid sample counts are rejected", invalid ["sine","9","1","0","0","1","0"])
  , ("math: invalid duration is rejected", invalid ["sine","8","1","0","0","0","0"])
  , ("math: unknown source rule is rejected", invalid ["unknown","8","1","0","0","1","0"])
  ]
  where
    config = defaultMathConfig {reverseOn=True,durationFactor=2,harmonyBy=7}
    recurrenceConfig = defaultMathConfig {sourceRule="recurrence",sampleCount=32}
    original = originalNotes config
    shifted = transposeNotes 7 original
    reversed = reverseNotes original
    stretched = stretchNotes 2 original
    harmonized = harmonizeNotes 7 original
    pitches = map notePitch harmonized
    timing note = (noteStart note,noteDuration note)
    expected = sortOn (\note -> (noteStart note,noteVoice note))
      (harmonizeNotes 7 (stretchNotes 2 (reverseNotes (transposeNotes 7 original))))
    tidalCount cfg useResult =
      let spanTime = if useResult then durationFactor cfg else 1
      in length (T.queryArc (mathPattern cfg useResult) (T.Arc 0 spanTime))
    tidalStarts = sort [T.start (T.part event) | event <- T.queryArc (mathPattern config True) (T.Arc 0 2)]
    invalid args = case parseMathArgs args of Left _ -> True; Right _ -> False
