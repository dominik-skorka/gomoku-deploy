#!/usr/bin/env bash
# Tests measure_levels.sh with a stand-in for `gomoku`: no engine plays.
#
#   scripts/test_levels.sh
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export STATE=$work GOMOKU_TEST_PROGRAM=$work/gomoku
mkdir "$work/site"
cp -R scripts config "$work/site"
cd "$work/site"
# Levels of the test, so that new levels of the website do not break it.
cat >config/config.json <<'JSON'
{"levels": [
  {"id": "low", "api": "rust", "brain": "negamax", "overrides": {"depth": 2}},
  {"id": "middle", "api": "rust", "brain": "alphabeta", "overrides": {"depth": 2, "lmr": false, "time_limit_s": 3}},
  {"id": "high", "api": "rust", "brain": "threat", "overrides": {"time_limit_s": 60, "threat_search": "vct"}}
]}
JSON
# Writes the summary in the file `summary` as the result, or fails.
cat >"$work/gomoku" <<'GOMOKU'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >>"$STATE/calls"
[ ! -e "$STATE/broken" ] || exit 1
echo "progress"
while [ "$1" != --out ]; do shift; done
cp "$STATE/summary" "$2"
GOMOKU
chmod +x "$work/gomoku"

summary() { # WINS_A SCORE LOW HIGH ELO ELO_LOW ELO_HIGH
  jq --null-input --argjson wins "$1" --argjson score "$2" --argjson low "$3" --argjson high "$4" \
    --argjson elo "$5" --argjson elo_low "$6" --argjson elo_high "$7" '{summary: {
      wins_a: $wins, wins_b: (40 - $wins), draws: 0, score: $score, score_low: $low, score_high: $high,
      elo: $elo, elo_low: $elo_low, elo_high: $elo_high, a_ms_per_move: 12.6, b_ms_per_move: 3}}' >"$work/summary"
}
passed=0
# expect NAME ok|fail TEXT ARGUMENTS...: the result, and a part of what it says.
expect() {
  local name=$1 wanted=$2 text=$3 result=ok output
  shift 3
  rm -f "$work/calls"
  output=$(scripts/measure_levels.sh "$@" 2>"$work/errors") || result=fail
  if [ "$result" != "$wanted" ] || [[ $output$(cat "$work/errors") != *"$text"* ]]; then
    echo "FAILED: $name: expected $wanted with '$text', got $result: $output $(cat "$work/errors")" >&2
    exit 1
  fi
  passed=$((passed + 1))
  echo "ok    $name"
}
called() {
  [ "$(cat "$work/calls")" = "$1" ] || { echo "FAILED: $2: $(cat "$work/calls")" >&2; exit 1; }
  passed=$((passed + 1))
  echo "ok    $2"
}

summary 34 0.85 0.7234 0.977 301.3 166.2 653.9
expect "a finite difference" ok "| middle/low | 34 | 6 | 0 | 85% (72.3% to 97.7%) | +301 (+166 to +654) | 13 / 3 |"
sed -i 's/^match //; s/ --games.*//' "$work/calls"
called "$(cat <<'CALLS'
--a alphabeta,depth=2,lmr=false,time_limit_s=3 --b negamax,depth=2,time_limit_s=10
--a threat,time_limit_s=10,threat_search=vct,probe_threads=1 --b alphabeta,depth=2,lmr=false,time_limit_s=3
--a negamax,depth=2,evaluator=pattern_open3,time_limit_s=10 --b negamax,depth=2,time_limit_s=10
--a alphabeta,depth=1,vcf_depth=0,qs_vcf_depth=0,threat_extensions=0,early_game_max_candidates=5,max_candidates=5,time_limit_s=10 --b negamax,depth=2,evaluator=pattern_open3,time_limit_s=10
--a alphabeta,depth=2,lmr=false,time_limit_s=3 --b alphabeta,depth=1,vcf_depth=0,qs_vcf_depth=0,threat_extensions=0,early_game_max_candidates=5,max_candidates=5,time_limit_s=10
CALLS
)" "neighbouring levels, then the unchanged reference engines, weaker first"
expect "the sum over the references" ok "middle/low over the reference engines: about 904 Elo"
expect "one pair" ok "| high/middle |" --pair high/middle --games 40 --seed 7 --jobs 2
called "match --a threat,time_limit_s=10,threat_search=vct,probe_threads=1 --b alphabeta,depth=2,lmr=false,time_limit_s=3 --games 40 --seed 7 --jobs 2 --out $(sed 's/.*--out //' "$work/calls")" \
  "settings of the levels, false ones too, and the limit of the server"
sed -i 's/{"depth": 2}/{"depth": 4}/' config/config.json
expect "one pair with a changed level" ok "| middle/low |" --pair middle/low
[[ $(cat "$work/calls") = *"--b negamax,depth=4,time_limit_s=10 "* ]] || { echo "FAILED: the changed level: $(cat "$work/calls")" >&2; exit 1; }

summary 40 1 0.907 1 null 394.7 null
expect "every game won" ok "| at least +395 |"
expect "no sum without a difference" ok "no estimate"
summary 0 0 0 0.093 null null -394.7
expect "every game lost" ok "| at most -395 |"
summary 40 1 0 1 null null null
expect "too few games for a limit" ok "| no estimate |"
summary 38 0.95 0.84 1 511.5 288.2 null
expect "no upper limit" ok "+512 (+288 to no upper limit)"
summary 20 0.5 0.4 0.6 -1e-13 -70 70
expect "equal engines" ok "| 0 (-70 to +70) |"
summary 2 0.05 0 0.16 -511.5 null -288.2
expect "no lower limit" ok "-512 (no lower limit to -288)"

touch "$work/broken"
expect "a match that fails" fail "FAILED: the match middle/low"
rm "$work/broken"
expect "an unknown pair" fail "there is no pair low/middle" --pair low/middle
expect "an unknown option" fail "unknown option --game" --game 2
expect "an option without a value" fail "--games needs a value" --games
cp config/config.json "$work/config"
jq '.levels[2].overrides.fallback = {}' "$work/config" >config/config.json
expect "a level with a nested table" fail "changes a nested table"
cp "$work/config" config/config.json
sed -i '0,/"rust"/s//"python"/' config/config.json
expect "a level on another server" fail "all on the Rust server"
echo "$passed checks passed"
