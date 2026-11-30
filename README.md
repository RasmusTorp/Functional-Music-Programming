# Functional Music Programming: baseline experiment

Rasmus Torp and Aniket Satish Kulkarni

This is a proposed baseline built from the project description, before any
of Rasmus's implementation has been pushed. It is not a reconstruction of
unseen code.

## What we are trying to do

Describe music as immutable Haskell expressions; use functions to transform
and combine those expressions; interpret the result through TidalCycles
and SuperDirt. Later, use the same explicit expression representation as
the input to a visualization.

The first research question is: can a small set of functional abstractions
produce useful, concise musical variation? A second question, for later,
is whether a graph helps explain the composition and its reuse.

This baseline is a tiny embedded language (Haskell constructors and
functions). It has no custom text parser or independent musical timing
semantics. Tidal provides mini-notation, pattern timing and scheduling;
SuperDirt produces sound.

## Requirements and validation status

Use a machine with GHC, Cabal, and the Tidal/SuperDirt stack available.
The Haskell package declares a dependency on Tidal >= 1.9 and < 2.
Cabal may need network access and platform dependencies to build Tidal;
an editor's working Tidal environment may use a different package database.
Use the same toolchain as your existing installation where possible.

Verified on November 30, 2026 in WSL Ubuntu 22.04, as the existing root user:

- GHC 9.6.7
- Cabal 3.12.1.0
- Tidal 1.10.3 (with tidal-core 1.10.2 and tidal-link 1.2.2)
- cabal build all: PASS
- cabal test pattern-checks --test-show-details=direct: all 18 checks PASS
- cabal run music-lab -- --explain: all six expressions printed successfully

The checks validate event counts, onset timing, reversal, layering, folds,
and bounded recursion. SuperDirt startup and the WSL-to-Windows connection have been verified.
Audible output has not been independently confirmed.

## Run it

From PowerShell, select the distro where the toolchain is installed:

    wsl -d Ubuntu-22.04

Then inside WSL:

    source /root/.ghcup/env
    cd /mnt/c/Repository/Projects/Functional-Music-Programming

The PATH entry is also in this distro's /root/.bashrc for new interactive
shells. Ubuntu 20.04 is a separate distro and does not have this installation.
The source files remain in C:/Repository/Projects, outside OneDrive.

First build and check event semantics without starting any audio engine:

    cabal build all
    cabal test pattern-checks --test-show-details=direct
    cabal run music-lab -- --explain

## Playback on this Windows + WSL setup

Windows currently reserves UDP 57061-57160 on this machine. A direct bind
test failed on 57120 and succeeded on 57200 and 57210. This explains the
SuperCollider _GetLangPort startup error; reinstalling SuperDirt is not needed.

The installed 3.14.1 IDE does not expose a language-port preference, so the
project uses a separate command-line SuperCollider backend. The IDE can
remain open for editing, but its default interpreter is not this backend.
Do not evaluate the project startup file inside the default-port IDE process.

Open Windows PowerShell and run:

    & "C:/Program Files/SuperCollider-3.14.1/sclang.exe" -u 57200 "C:/Repository/Projects/Functional-Music-Programming/examples/start-superdirt.scd"

Or run examples/start-audio.ps1 from Windows PowerShell if your local script
execution policy permits it. Keep that terminal open. The backend uses:

- sclang / SuperDirt: UDP 57200
- scsynth audio server: UDP 57210

Wait for:

    MUSIC LAB READY: SuperDirt UDP 57200; audio server UDP 57210

A short, silent startup test reached that message successfully and then
shut down its test instance. This confirms the language interpreter, audio
server and sample loading initialize on the alternative ports. It does not
yet establish audible output or WSL-to-Windows delivery.

In another terminal, using WSL Ubuntu 22.04:

    source /root/.ghcup/env
    cd /mnt/c/Repository/Projects/Functional-Music-Programming
    WINDOWS_HOST=$(ip route show default | awk '{print $3; exit}')
    cabal run music-lab -- --play "$WINDOWS_HOST" 57200

That host command assumes WSL's default NAT networking. Windows firewall
settings may still affect delivery.
If there is no sound, check OSC delivery and the selected output device.
The startup test selected the Windows default, Steam Streaming Speakers.

Select 1-6, s to silence playback, or q to leave the player.
The player sets 120 BPM assuming four beats per cycle and starts silently.
Switching selections replaces the same playback slot; changes are not
guaranteed next-cycle-boundary transitions.

To stop the backend, enter these lines in its Windows sclang terminal:

    s.quit;
    0.exit;

## The six experiments

| Key | Experiment | Expected events in cycle [0,1) | Listen for |
| --- | --- | --- | --- |
| 1 | Original rhythm | 2 | Kick, rest, snare, rest |
| 2 | Pass the rhythm to faster 2 | 4 | Twice as many hits |
| 3 | Reuse original and faster rhythm together | 6 | Original on the left, faster version on the right |
| 4 | Fold over [faster 2, backwards] | 4 | Reversed rhythm running twice as fast |
| 5 | Apply faster 2 recursively twice to hh*4 | 16 | Sixteen hi-hat hits per cycle |
| 6 | Bounded mutual recursion | 8 | A four-times-faster version of the reversed base |

Event counts include simultaneous events separately. A count alone does
not validate ordering or timing, so checks also compare event signatures
and the expected expression structure. Passing these checks does not
prove the audio engine is working.

## Read the language

In src/MusicLab.hs:

    base = Sample "bd ~ sn ~"
    fasterBase = faster 2 base
    reused = layer [base, fasterBase]
    folded = applyTransforms [faster 2, backwards] base
    recursive = repeatTransform 2 (faster 2) hats
    mutual = alternateA 3 base

- Immutable values: fasterBase constructs a new expression; base remains.
- Higher-order functions: repeatTransform accepts another function.
- Folds: applyTransforms uses foldr to compose a list of functions.
  [f, g] means f . g, so g runs first.
- Recursion: repeatTransform calls itself with a decreasing integer.
- Mutual recursion: alternateA calls alternateB and alternateB calls
  alternateA. Both reduce the bound and stop at zero.

The interpreter toTidal handles Sample, Faster, Backwards and Layer.
The current demos assume valid Tidal mini-notation and positive speed
factors. The constructors do not yet enforce those constraints.

## What recursion does and does not mean here

The recursive functions construct a FINITE music expression before it is
interpreted. This demonstrates recursion and mutual recursion while keeping
the demo predictable. It is not an infinite feedback engine, and it does
not require cyclic graph evaluation. Repetition during playback is handled
by Tidal's patterns, separately from recursion in our Haskell definitions.

A later graph of the expanded expression will be a tree. Capturing shared
definitions as shared graph nodes requires explicit names/references or
node IDs; ordinary Haskell value reuse does not preserve that identity in
this data structure. Showing recursive references as graph cycles would
also require representing those references before finite expansion.

## What this gives us for visualization later

The Music datatype preserves the supported composition structure, so a
visualizer can inspect it instead of trying to recover arbitrary Haskell
functions. This is a foundation, not a graph exporter or an evaluation trace.

Future work, in order:
1. Agree with Rasmus on the supported expression representation.
2. Add explicit names/references if shared nodes are required.
3. Export nodes, edges and parameters.
4. Associate musical events with node IDs and scheduled timestamps.
5. Render the graph, then add activity highlights.

Deferred: custom syntax/parser, unrestricted recursion, feedback/sidechain
routing, melody harmonization, graph UI, and animation.

## Live coding versus this smoke test

The command-line player switches between already compiled expressions.
That verifies live pattern replacement, but it is not yet a full editor
that evaluates newly typed Haskell code. Edit MusicLab.hs and rebuild to
change these examples. Integrating an editor/REPL is a separate step.

## A short explanation for a meeting

"We are testing a small functional music language embedded in Haskell.
A rhythm is an immutable value. Functions create variations, higher-order
functions let us supply transformations, folds compose them, and bounded
recursion builds more complex expressions. We interpret those expressions
using TidalCycles and let SuperDirt play them. Once that works, the explicit
expression structure will provide the starting point for our graph view."

## Branch and collaboration

Development branch: aniket-visualization. This baseline is kept on that
branch for review and integration; it has not been merged into main.
The remote repository had no commits when this baseline was prepared.
Any new main branch should share this history, or integrate the baseline
explicitly if another initial history has already been created.

## References

- Tidal introduction: https://tidalcycles.org/docs/
- Pattern model: https://tidalcycles.org/docs/innards/what_is_a_pattern/
- Tutorial: https://tidalcycles.org/docs/getting-started/tutorial/
- Startup: https://tidalcycles.org/docs/getting-started/tidal_start/
