# The full signature inventory is an experiment report. Keep only the
# architectural boundaries mandatory, independently of private type layout.
# Input has already been normalized by publicapi.nim. Include generic
# constraints, parameter types, modes and defaults, but not parameter names
# or the result type. A removed proc must not buy a different overload.
function overload(    key,i,token,depth,params) {
  key = $1
  for (i = 3; i <= NF; i++) {
    token = $i
    if (token ~ /^\(params/) params = 1
    if ($(i-1) != "(param") key = key " " token
    depth += gsub(/\(/, "", token)
    depth -= gsub(/\)/, "", token)
    if (params && !depth) break
  }
  return key
}
NR == FNR {
  if ($2 == "func") pure[$1] = 1
  if ($2 == "proc") previous[overload()] = 1
  next
}
$2 == "proc" && ($1 in pure) && !(overload() in previous) {
  print "Unexpected proc for func API:", overload() > "/dev/stderr"
  failed = 1
}
$2 ~ /^\((export|fromexport|exportexcept)$/ && $3 ~ /^simdfony\/private\// {
  if (($1 == "dispatch" || $1 == "multiversion") && $2 == "(fromexport" &&
      $3 == "simdfony/private/trusted/selection.nim") {
    for (i = 4; i <= NF; i++) {
      name = $i
      sub(/\)$/, "", name)
      if (name !~ /^(SimdLevel|avx2|avx512|detectSimd|scalar|simd128|supported)$/) {
        print "Unexpected private re-export:", $0 > "/dev/stderr"
        failed = 1
      }
    }
  } else {
    print "Unexpected private re-export:", $0 > "/dev/stderr"
    failed = 1
  }
}
END {exit failed+0}
