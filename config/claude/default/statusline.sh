#!/usr/bin/env bash
# claude code status line: context, cost and cache on the left; rate limits, version, model and
# effort on the right
#   46.2k (5%) · $1.23 · →14:35    5h 2% ↻16:00 · 7d 10% ↻Thu 09h · v2.1.318 | Opus 5.5 · medium
# rate-limit percentages turn green → yellow (≥50%) → red (≥80%); the context % fades from green
# through yellow to red as it nears auto-compaction; the cache expiry is blue, or yellow "cold";
# labels, separators, cost and version are dimmed; tokens, model and effort stay plain.
# leave a small margin so the line never wraps
cols=$(( ${COLUMNS:-80} - 4 ))
jq -r --argjson cols "$cols" '
  # a segment is a list of [text, ansi-code] parts; code "" means no styling
  def dim: [., "2"];
  def plain: [., ""];
  def level: if . >= 80 then "31" elif . >= 50 then "33" else "32" end;
  def pct: [ "\(round)%", level ];
  # truecolor gradient over 0–100: green → yellow at 50 → red at 100
  def mix($a; $b; $t): $a + ($b - $a) * $t | round;
  def gradient: ([[., 0] | max, 100] | min) as $p
    | (if $p < 50 then [[80, 200, 120], [230, 200, 60], $p / 50]
       else [[230, 200, 60], [230, 70, 70], ($p - 50) / 50] end) as [$a, $b, $t]
    | "38;2;\(mix($a[0]; $b[0]; $t));\(mix($a[1]; $b[1]; $t));\(mix($a[2]; $b[2]; $t))";
  def raw: map(.[0]) | join("");
  def styled: map(if .[1] == "" then .[0] else "\u001b[\(.[1])m\(.[0])\u001b[0m" end) | join("");
  def segments: map(select(. != null));
  # join segments with a dim separator, returning one flat list of parts
  def joined: [ to_entries[] | (if .key > 0 then [" · " | dim] else [] end) + .value ] | add // [];
  # reset time as epoch seconds; accept a number or an ISO 8601 string
  def epoch: if type == "number" then . elif type == "string"
    then (sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | try fromdateiso8601 catch null) else null end;
  # a window: label, used %, then a dim reset time (HH:MM today, else weekday + hour)
  def window($label; $fmt):
    if .used_percentage == null then null
    else [($label | dim), (.used_percentage | pct)]
      + ((.resets_at | epoch) as $r
         | if $r == null or $r <= now then []
           elif ($r | strflocaltime("%F")) == (now | strflocaltime("%F"))
             then [[" ↻\($r | strflocaltime("%H:%M"))", "2"]]
           else [[" ↻\($r | strflocaltime($fmt))", "2"]] end)
    end;

  .context_window as $c
  | ($c.current_usage // {}) as $u
  | (($u.input_tokens // 0) + ($u.cache_creation_input_tokens // 0) + ($u.cache_read_input_tokens // 0)) as $t
  # used_percentage is measured against the effective window (~400k on a 1M model, where
  # auto-compaction happens): it drives the color, while the number shown is the share of the
  # real window size, falling back to the reported value if the size is missing
  | (if ($c.context_window_size // 0) > 0 then $t * 100 / $c.context_window_size
     else ($c.used_percentage // 0) end) as $real
  | [ "\($real | round)%", ($c.used_percentage // $real | gradient) ] as $pct
  | [ (if $t >= 1000 then "\(($t / 100 | floor) / 10)k" else "\($t)" end | plain),
      (" (" | plain), $pct, (")" | plain) ] as $ctx

  | (.rate_limits.five_hour // {} | window("5h "; "%a %H:%M")) as $five
  | (.rate_limits.seven_day // {} | window("7d "; "%a %Hh")) as $seven

  # claude code re-runs the status line at expiry, but that timer can be late (sleep, idle), so
  # check the clock here too instead of trusting a possibly stale `warm`
  | (.prompt_cache as $p
     | if $p == null then null
       elif $p.warm and $p.expires_at and $p.expires_at > now
         then [["→\($p.expires_at | strflocaltime("%H:%M"))", "34"]]
       else [["cold", "33"]] end) as $cache

  # session cost in gray, always with two decimals
  | (.cost.total_cost_usd
     | if . == null then null
       else (. * 100 | round) as $cents
       | [["$\($cents / 100 | floor).\($cents % 100 | tostring | if length < 2 then "0" + . else . end)", "2"]]
       end) as $cost

  | ([$ctx, $cost, $cache] | segments | joined) as $left
  | ([ $five, $seven,
       ([ (if .version then ["v\(.version) | ", "2"] else null end),
          ((.model.display_name // .model.id) | if . then plain else null end) ] | segments
          | if length > 0 then . else null end),
       (.effort.level | if . then [plain] else null end)
     ] | segments | joined) as $right

  | ([$cols - ($left | raw | length) - ($right | raw | length), 1] | max) as $pad
  | ($left | styled) + (" " * $pad // "") + ($right | styled)
'
