module Main where
import MatrixMusic
import Control.Monad (forM_,unless)
import Data.Either (isLeft)
import System.Exit (die)
import qualified Sound.Tidal.Context as T
import qualified System.Random as R
check label condition = unless condition (die ("FAIL " ++ label))
main = do
 forM_ sourceIds $ \source -> forM_ ["position","pitch"] $ \mode -> do
  let Right cfg = parseConfig [source,mode,"42","0","0","-"]
      m = buildModel cfg
  check "bounded walk" (length (path m)<=limit cfg)
  check "seed reproducibility" (path m==path (buildModel cfg))
  check "uses positive edges" (all (\(a,b)->weights m!!a!!b>0) (zip (path m) (drop 1 (path m))))
  check "normalized rows" (all (\row->sum row==0 || abs(sum row-1)<1e-10) (probabilities m))
  check "transition counts" (sum (map sum (weights m))==fromIntegral(length(reference m)-1))
  if mode=="position" then check "exact score reproduction" (generated m==reference m) else pure ()
 let rendered = T.queryArc (toTidal jingle) (T.Arc 0 4)
     starts = scanl (+) 0 (map beats jingle)
     expected = zipWith (\a b -> Just (T.Arc (a/4) (b/4))) starts (tail starts)
 check "Tidal event timings match the reference" (map T.whole rendered==expected)
 let Right pitchCfg = parseConfig ["jingle","pitch","42","11","0","-"]
     merged = buildModel pitchCfg
     edited = buildModel (pitchCfg {customWeights=Just [[0,1,0,0],[0,0,1,0],[0,0,0,1],[1,0,0,0]]})
 check "known Christmas counts" (weights merged!!2==[0,0,6,1])
 check "edited matrix changes route" (take 5 (path edited)==[2,3,0,1,2])
 forM_ ["NaN","Infinity","-1"] $ \bad ->
  check "reject invalid matrix weights" (isLeft (parseConfig ["jingle","pitch","42","11","0",concat (replicate 15 (bad++","))++bad]))
 check "Christmas phrase duration" (sum(map beats jingle)==16)
 check "terminal row stops" (walk 100 [[0]] 0 (R.mkStdGen 1)==[0])
 check "zero edges skipped" (walk 3 [[0,1],[0,1]] 0 (R.mkStdGen 1)==[0,1,1])
 forM_ [["jingle","pitch","42","0","0","-1"],["jingle","pitch","42","129","0","-"],["unknown","pitch","42","0","0","-"]] $ \args ->
  check "reject invalid input" (isLeft(parseConfig args))
 putStrLn "PASS: all sources, exact scores, counts, normalization, seeded walks, terminal states and validation"
