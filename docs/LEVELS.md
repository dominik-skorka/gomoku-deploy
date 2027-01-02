# How far apart the difficulty levels are

The levels of the website are in [`config/levels-v1.json`](../config/levels-v1.json).
This document says how the distance between them is measured, what the
measurement cannot tell, and what it gave.

## Measure

```bash
scripts/measure_levels.sh > levels.md
```

It needs Git, `jq` and Cargo.  The first run builds the engines, from the commit
of gomoku-rs in `config/release.json`.  A full run takes about half an hour on four
cores; the progress is on the screen, the report in the file.  For a quick look
at one pair:

```bash
scripts/measure_levels.sh --pair hard/medium --games 40
```

`--seed 2` plays other openings.  The engines play with the settings of the
levels, those of `gomoku.toml` in the server's image, and the server's limit of
10 s for a move.  One setting differs: a level with the engine `threat` searches
on one thread, the server's on four, because the games already use all cores.  A level that
changes a nested table (`fallback`, `threats`) is refused: the server replaces
such a table whole, `gomoku match` only the keys that are named.  How
`gomoku match` plays and counts:
[CLI.md of gomoku-rs](https://github.com/dominik-skorka/gomoku-rs/blob/main/docs/CLI.md#match).

## Read the report

The Elo difference is a score on another scale: +100 is 64% of the points, +200
is 76%, +400 is 91%.  A draw counts as half a point.  The interval in brackets
holds the true value in 95 of 100 such measurements.  If two intervals overlap
widely, the difference between them is not shown.

Between neighbouring levels one engine can win nearly every game.  The
difference is then uncertain, or has only a lower limit ("at least").  So two
reference engines stand between the two lowest levels.  They are not offered to
players and stay unchanged when the levels change:

| Engine | Settings |
|---|---|
| `reference-1` | `negamax` depth 2 with the evaluator `pattern_open3` |
| `reference-2` | `alphabeta` depth 1 without any search for forced wins, 5 candidate moves |

Settings that they do not name come from `gomoku.toml`.  So results can be
compared only for the same commit of gomoku-rs, which the report names: after a
new one, measure the old levels again too.

A new Medium is compared with `reference-2`, before and after the change.  Medium
now has the settings of `reference-2` itself, so that match ends 50% by design.

## Limits

- **It is not how often a person wins.**  It says which engine is stronger, not
  how hard it feels.  That needs [games of people](#games-of-people).
- The sum over the reference engines is an estimate: strength does not add up
  exactly from one pair to the next.
- Some openings favour one colour so much that both engines win with it.  Each
  opening is played with both colours, so this is fair, but it pulls scores
  towards 50%.
- Hard and Master stop thinking after a time, so they play weaker on a slower
  computer.  For Master this matters much: with 3 s instead of 10 s for a move
  its lead over Hard [nearly disappeared](#stronger-master-2027-01-01).  Compare
  runs from similar machines, with the same `--jobs`.

## Games of people

The target for Medium (Dominik, 2026-12-31): the player wins about every other
game.  The player of this target is Dominik.  Easy stays as it is.

1. Play 20 games on the level, 10 with each colour, without undo, and save each
   one to one directory when it is over.
2. Count them there:

   ```bash
   jq --slurp --arg level medium '
     map(select(any(.players[]; .settings.level_id == $level))
         | .result.winner as $winner
         | if .result == null then "not finished"
           elif $winner == null then "drawn"
           elif any(.players[]; .stone == $winner and .settings.level_id == $level) then "level won"
           else "player won" end)
     | group_by(.) | map({(.[0]): length}) | add' *.json
   ```

20 games are few.  With 10 wins the true share is between about 30% and 70%, so
they tell "about half" from "almost never", but not 45% from 55%.

## Results

### Stronger Master, 2027-01-01

Master is now `alphabeta` with depth 10, Hard the same engine with depth 6
([gomoku-rs#171](https://github.com/dominik-skorka/gomoku-rs/issues/171)).  Before
that it was `threat`.  Easy, Medium and Hard are unchanged.  gomoku-rs at
`df02edf`, 200 games per pair and seed, x86_64 with 4 cores:

| Pair (A/B) | Seed | A won | B won | Drawn | Score of A (95% interval) | Elo A - B (95% interval) | ms per move, A / B |
|---|---|---|---|---|---|---|---|
| old master/hard, four threads | 1 | 102 | 97 | 1 | 51.2% (46.4% to 56.1%) | +9 (-25 to +43) | 756 / 421 |
| old master/hard, four threads | 2 | 100 | 99 | 1 | 50.2% (45.5% to 55%) | +2 (-31 to +35) | 793 / 434 |
| master/hard | 1 | 127 | 71 | 2 | 64% (58.5% to 69.5%) | +100 (+60 to +143) | 2184 / 584 |
| master/hard | 2 | 120 | 76 | 4 | 61% (56% to 66%) | +78 (+42 to +115) | 2286 / 707 |

- Both seeds together: Master won 247 and lost 147 of 400 games, +89 Elo (+62 to
  +116).  The target was an interval that lies above +50.
- The old Master was not stronger than Hard with the four threads of the server
  either: 202 to 196, +5 Elo (-18 to +28).  These two matches ran 3 games at
  once, the others 4.
- Half of the new Master's moves take a few milliseconds, 20% take 5 s or more.
  The slowest took 10.01 s.  It uses one core, the old one up to four.

Other settings were compared with Hard in 200 games each, 4 at once, one thread
per engine.  The openings were chosen so that neither colour was far ahead, so
these numbers can't be compared with the other tables:

| Master as | Won : lost | Elo (95% interval) | ms per move |
|---|---|---|---|
| `threat`, as before | 104 : 94 | +17 (-21 to +56) | 996 |
| `threat`, searches up to depth 10, 3 s in defence and 6 s otherwise | 110 : 87 | +40 (-2 to +84) | 2013 |
| `threat`, searches up to depth 10 for up to 10 s | 118 : 81 | +65 (+25 to +106) | 2416 |
| `threat`, up to depth 10 for up to 10 s outside defence, `defence_policy` "constrained", no check for the opponent's wins by threes | 102 : 97 | +9 (-32 to +50) | 2245 |
| `alphabeta`, depth 10, 3 s | 105 : 91 | +24 (-16 to +65) | 1051 |
| `alphabeta`, depth 10, 10 s | 134 : 64 | +127 (+82 to +177) | 2596 |

### Easier Medium, 2026-12-31

Medium is now `alphabeta` depth 1 without any search for forced wins and with 5
candidate moves ([#99](https://github.com/dominik-skorka/gomoku-deploy/issues/99)).
Easy, Hard and Master are unchanged.  gomoku-rs 0.2.1 (`f829069`), 200 games per
pair and seed, on the same kind of computer as the baseline:

| Pair (A/B) | Seed | A won | B won | Drawn | Score of A (95% interval) | Elo A - B (95% interval) | ms per move, A / B |
|---|---|---|---|---|---|---|---|
| medium/easy | 1 | 189 | 10 | 1 | 94.8% (91% to 98.5%) | +503 (+402 to +726) | 1 / 39 |
| hard/medium | 1 | 183 | 17 | 0 | 91.5% (87.4% to 95.6%) | +413 (+337 to +534) | 152 / 0 |
| medium/easy | 2 | 185 | 14 | 1 | 92.8% (88.9% to 96.6%) | +443 (+361 to +581) | 1 / 35 |
| hard/medium | 2 | 184 | 16 | 0 | 92% (88% to 96%) | +424 (+346 to +552) | 202 / 0 |

- The new Medium is weaker than the old one, against which it won 66 of 400 games
  (medium/reference-2 in the baseline).
- It is still clearly above Easy, which won 24 of 400 games.
- Hard won 367 of 400 games against it, 345 of 400 against the old one.
- Dominik played against it and found the level right.  The number of games and
  the score were not recorded, so the share of games that he wins is not known.

### Baseline, 2026-12-31, before the easier Medium

The levels of the website 0.6.0-dev: easy = `negamax` depth 2, medium =
`alphabeta` depth 2 with `vcf_depth` 0, hard = `alphabeta`, master = `threat`.

gomoku-rs 0.2.1 (`f829069`), 200 games per pair, seed 1, board 15x15, 4 games at once, x86_64 with 4 cores

| Pair (A/B) | A won | B won | Drawn | Score of A (95% interval) | Elo A - B (95% interval) | ms per move, A / B |
|---|---|---|---|---|---|---|
| medium/easy | 196 | 3 | 1 | 98.3% (95.7% to 100%) | +700 (+538 to no upper limit) | 17 / 35 |
| hard/medium | 176 | 23 | 1 | 88.3% (83.8% to 92.7%) | +350 (+285 to +442) | 291 / 11 |
| master/hard | 99 | 101 | 0 | 49.5% (44.8% to 54.2%) | -3 (-36 to +29) | 917 / 394 |
| reference-1/easy | 105 | 68 | 27 | 59.3% (52.6% to 65.9%) | +65 (+18 to +115) | 73 / 72 |
| reference-2/reference-1 | 179 | 21 | 0 | 89.5% (85.2% to 93.8%) | +372 (+304 to +473) | 1 / 42 |
| medium/reference-2 | 165 | 35 | 0 | 82.5% (77.4% to 87.6%) | +269 (+214 to +340) | 8 / 0 |

medium/easy over the reference engines: about 707 Elo (sum of the three steps, an estimate)

The same with other openings.  The match hard/medium was repeated, because the
computer had other work during the first one (+301, +244 to +376):

gomoku-rs 0.2.1 (`f829069`), 200 games per pair, seed 2, board 15x15, 4 games at once, x86_64 with 4 cores

| Pair (A/B) | A won | B won | Drawn | Score of A (95% interval) | Elo A - B (95% interval) | ms per move, A / B |
|---|---|---|---|---|---|---|
| medium/easy | 191 | 8 | 1 | 95.8% (92.5% to 99%) | +541 (+436 to +800) | 13 / 36 |
| hard/medium | 169 | 30 | 1 | 84.8% (80% to 89.5%) | +298 (+241 to +373) | 398 / 17 |
| master/hard | 106 | 93 | 1 | 53.3% (48.9% to 57.6%) | +23 (-8 to +53) | 917 / 350 |
| reference-1/easy | 100 | 74 | 26 | 56.5% (49.9% to 63.1%) | +45 (0 to +93) | 69 / 68 |
| reference-2/reference-1 | 182 | 18 | 0 | 91% (86.6% to 95.4%) | +402 (+325 to +526) | 1 / 39 |
| medium/reference-2 | 169 | 31 | 0 | 84.5% (79.7% to 89.3%) | +295 (+237 to +369) | 6 / 0 |

medium/easy over the reference engines: about 742 Elo (sum of the three steps, an estimate)

- Medium is far above Easy, which won 11 of 400 games: +541 and
  +700 measured directly, about 707 and 742 over the reference engines.
- Hard is 300 to 350 Elo above Medium, about half of that distance.
- **Master is not measurably stronger than Hard**: 205 to 194 games in both runs
  together, although it thinks more than twice as long.  A difference of a few
  tens of Elo could still be there.
- The two runs differ by up to 160 Elo for Medium against Easy and by about 50 at
  most for the other pairs, always within the intervals.
- The Medium of that time had `vcf_depth` 0 but took `qs_vcf_depth` 6 and
  `threat_extensions` 2 from `gomoku.toml`, so it still looked for forced wins at
  the end of each line.
