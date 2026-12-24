# The full signature inventory is an experiment report. Keep only the
# architectural boundaries mandatory, independently of private type layout.
NR == FNR {
  if ($2 == "func") pure[$1] = 1
  if ($2 == "proc") previous[$1]++
  next
}
$2 == "proc" && ($1 in pure) && ++current[$1] > previous[$1] {
  print "Unexpected proc for func API:", $1 > "/dev/stderr"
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
