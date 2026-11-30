module MusicLab
  ( Music (..), toTidal, faster, backwards, layer, applyTransforms
  , repeatTransform, alternateA, alternateB
  , base, hats, fasterBase, reused, folded, recursive, mutual, demos
  ) where

import Data.String (fromString)
import qualified Sound.Tidal.Context as T

-- These are inspectable music expressions, not opaque Haskell functions.
-- A Sample contains Tidal mini-notation. We do not implement a new parser.
data Music
  = Sample String
  | Faster Rational Music
  | Backwards Music
  | Layer [Music]
  deriving (Eq, Show)

faster :: Rational -> Music -> Music
faster = Faster

backwards :: Music -> Music
backwards = Backwards

layer :: [Music] -> Music
layer = Layer

-- [f, g] means f . g: the rightmost transformation runs first.
applyTransforms :: [Music -> Music] -> Music -> Music
applyTransforms = foldr (.) id

-- Bounded recursion constructs a finite expression before playback.
-- Zero and negative counts return the original expression.
repeatTransform :: Int -> (Music -> Music) -> Music -> Music
repeatTransform count transform music
  | count <= 0 = music
  | otherwise = transform (repeatTransform (count - 1) transform music)

-- Mutual recursion: A calls B and B calls A, decreasing the same bound.
alternateA :: Int -> Music -> Music
alternateA count music
  | count <= 0 = music
  | otherwise = faster 2 (alternateB (count - 1) music)

alternateB :: Int -> Music -> Music
alternateB count music
  | count <= 0 = music
  | otherwise = backwards (alternateA (count - 1) music)

-- Interpret our small language as an ordinary Tidal control pattern.
-- These demo constructors assume valid mini-notation and positive speed.
toTidal :: Music -> T.ControlPattern
toTidal (Sample notation) = T.sound (fromString notation)
toTidal (Faster factor music) = T.fast (pure factor) (toTidal music)
toTidal (Backwards music) = T.rev (toTidal music)
toTidal (Layer music) = T.stack (map toTidal music)

base, hats, fasterBase, reused, folded, recursive, mutual :: Music
base = Sample "bd ~ sn ~"
hats = Sample "hh*4"
fasterBase = faster 2 base
-- Reusing base does not mutate it. Pan makes the branches easier to hear.
-- Pan is added in the playback layer rather than in this tiny language.
reused = layer [base, fasterBase]
folded = applyTransforms [faster 2, backwards] base
recursive = repeatTransform 2 (faster 2) hats
mutual = alternateA 3 base

demos :: [(String, String, Music)]
demos =
  [ ("1", "Base: kick and snare; 2 events per cycle", base)
  , ("2", "Transformation: double the rate; 4 events per cycle", fasterBase)
  , ("3", "Immutable reuse: original plus faster branch; 6 events", reused)
  , ("4", "Fold: reverse, then double the rate; 4 events", folded)
  , ("5", "Higher-order recursion: double the hats twice; 16 events", recursive)
  , ("6", "Mutual recursion: A -> B -> A -> base; 8 events", mutual)
  ]
