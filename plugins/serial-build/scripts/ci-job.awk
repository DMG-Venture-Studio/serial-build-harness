# Whether one GitHub Actions job ran one step, from the job's JSON as json.awk prints it on stdin:
# "ran" when it is of the workflow $W, on the commit $SHA, and it and every step named $ST ended in
# success; "other" for a job of another workflow; "not" for anything else, an unread job included.
# Used by lib.sh sb_ci_suite, as: awk -F '\t' -f json-decode.awk -f ci-job.awk

{ v = dec(substr($0, length($1) + 2)) }
$1 == "workflow_name" { w = v }
$1 == "head_sha" { s = v }
$1 == "conclusion" { c = v }
$1 ~ /^steps\.[0-9]+\.name$/ { split($1, k, "."); nm[k[2]] = v }
$1 ~ /^steps\.[0-9]+\.conclusion$/ { split($1, k, "."); co[k[2]] = v }
END {
  if (w == "") { print "not"; exit }
  if (w != ENVIRON["W"]) { print "other"; exit }
  for (i in nm) if (nm[i] == ENVIRON["ST"]) { n++; if (co[i] == "success") g++ }
  print (s == ENVIRON["SHA"] && c == "success" && n > 0 && g == n) ? "ran" : "not"
}
