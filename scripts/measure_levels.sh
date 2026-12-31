#!/usr/bin/env bash
# Measures how far apart the difficulty levels of the website are: matches
# between engines with the settings of config/config.json.  The report, in
# Markdown, goes to the output, the progress to the error output.  The method,
# its limits and the results: docs/LEVELS.md.
#
#   scripts/measure_levels.sh [--games N] [--seed N] [--jobs N] [--pair A/B]
#
# --games  games of each pair, an even number (200)
# --seed   other openings with another number (1)
# --jobs   games at the same time, at most one per processor core (all cores)
# --pair   only this pair, e.g. medium/reference-2
#
# Needs Git, jq, and Cargo for the first run: it builds the engines from the
# commit of gomoku-rs in config/release.json, in ~/.cache/gomoku-levels.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
  echo "FAILED: $1" >&2
  exit 1
}

games=200 seed=1 jobs=$(getconf _NPROCESSORS_ONLN) only=
while [ $# -gt 0 ]; do
  [ $# -gt 1 ] || fail "$1 needs a value, or is unknown"
  case $1 in
    --games) games=$2 ;;
    --seed) seed=$2 ;;
    --jobs) jobs=$2 ;;
    --pair) only=$2 ;;
    *) fail "unknown option $1" ;;
  esac
  shift 2
done

# Engines between the two lowest levels, weaker first, because the higher one of
# those wins nearly every game and the direct difference is uncertain.  Keep
# them unchanged, or older results can no longer be compared.
references='[
  {"id": "reference-1", "brain": "negamax", "overrides": {"depth": 2, "evaluator": "pattern_open3"}},
  {"id": "reference-2", "brain": "alphabeta", "overrides": {"depth": 1, "vcf_depth": 0, "qs_vcf_depth": 0,
    "threat_extensions": 0, "early_game_max_candidates": 5, "max_candidates": 5}}
]'
jq --exit-status '(.levels | length) > 1 and all(.levels[]; .api == "rust")' config/config.json >/dev/null ||
  fail "config/config.json needs two levels or more, all on the Rust server"
jq --exit-status 'all(.levels[].overrides // {} | .[]; type != "object")' config/config.json >/dev/null ||
  fail "a level changes a nested table: the server replaces it whole, \`gomoku match\` only the named keys"

# Lines "A B spec-of-A spec-of-B", A the higher one.  As on the server, a move
# takes at most 10 s.  threat gets one thread, because the games use all cores.
pairs=$(jq --raw-output --argjson references "$references" '
  def spec:
    (.overrides // {})
    | .time_limit_s |= (if (. // 0) > 0 then ([., 10] | min) else 10 end)
    | to_entries | map(",\(.key)=\(.value)") | add;
  def engine: .brain + spec + (if .brain == "threat" then ",probe_threads=1" else "" end);
  def pair($a; $b): [$a.id, $b.id, ($a | engine), ($b | engine)] | join(" ");
  def steps: . as $all | range(1; length) | pair($all[.]; $all[. - 1]);
  (.levels | steps), (.levels[:1] + $references + .levels[1:2] | steps)' config/config.json)
[ -z "$only" ] || pairs=$(awk -v only="$only" '$1 "/" $2 == only' <<<"$pairs")
[ -n "$pairs" ] || fail "there is no pair $only"

revision=$(jq --raw-output '.components["gomoku-rs"].revision' config/release.json)
version=$(jq --raw-output '.components["gomoku-rs"].version' config/release.json)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The tests put a program of their own here.
gomoku=${GOMOKU_TEST_PROGRAM:-}
if [ -z "$gomoku" ]; then
  source=${XDG_CACHE_HOME:-$HOME/.cache}/gomoku-levels/$revision
  gomoku=$source/target/release/gomoku
  if [ ! -x "$gomoku" ]; then
    mkdir -p "$source"
    git init --quiet "$source"
    git -C "$source" fetch --quiet --depth 1 https://github.com/dominik-skorka/gomoku-rs.git "$revision"
    git -C "$source" checkout --quiet --force FETCH_HEAD
    (cd "$source" && cargo build --release --locked --package gomoku-cli) >&2
  fi
  # The settings that the server's image has; the engines find them here.
  export GOMOKU_CONFIG=$source/gomoku.toml
  cd "$source"
fi

cat <<REPORT
gomoku-rs $version (\`${revision:0:7}\`), $games games per pair, seed $seed, board 15x15, $jobs games at once, $(uname -m) with $(getconf _NPROCESSORS_ONLN) cores

| Pair (A/B) | A won | B won | Drawn | Score of A (95% interval) | Elo A - B (95% interval) | ms per move, A / B |
|---|---|---|---|---|---|---|
REPORT
while read -r a b spec_a spec_b; do
  echo "== $a/$b" >&2
  "$gomoku" match --a "$spec_a" --b "$spec_b" --games "$games" --seed "$seed" --jobs "$jobs" \
    --out "$work/match.json" >&2 </dev/null || fail "the match $a/$b"
  jq --raw-output --arg a "$a" --arg b "$b" '
    def percent: . * 1000 | round / 10 | "\(.)%";
    def elo: if . == null then "no limit" else round | if . == 0 then "0" elif . > 0 then "+\(.)" else "\(.)" end end;
    .summary | "| \($a)/\($b) | \(.wins_a) | \(.wins_b) | \(.draws) | " +
      "\(.score | percent) (\(.score_low | percent) to \(.score_high | percent)) | " +
      (if .elo != null then "\(.elo | elo) (\(if .elo_low then .elo_low | elo else "no lower limit" end) to \(if .elo_high then .elo_high | elo else "no upper limit" end))"
       elif .elo_low == null and .elo_high == null then "no estimate"
       elif .score > 0.5 then "at least \(.elo_low | elo)"
       else "at most \(.elo_high | elo)" end) +
      " | \(.a_ms_per_move | round) / \(.b_ms_per_move | round) |"' "$work/match.json"
  jq --compact-output --arg a "$a" --arg b "$b" '{a: $a, b: $b, elo: .summary.elo}' "$work/match.json" >>"$work/elo"
done <<<"$pairs"

# The way over the reference engines, when all of it was measured.
jq --raw-output --slurp '
  map(select((.a + .b) | contains("reference-")))
  | if length < 3 then empty
    elif any(.elo == null) then "\n\(.[-1].a)/\(.[0].b) over the reference engines: no estimate, a step has no Elo difference"
    else "\n\(.[-1].a)/\(.[0].b) over the reference engines: about \(map(.elo) | add | round) Elo (sum of the three steps, an estimate)" end' "$work/elo"
