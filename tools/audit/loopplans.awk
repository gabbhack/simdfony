# Resolve blend's actual calls through their local simdfonyVector aliases
# to Pack[N, float32]. Generated symbol numbers and type IDs are opaque.
# Array bodies also have this alias: it identifies the ISA entry, not the
# instructions ultimately selected by the compiler.
$1 ~ /^\((func|proc)/ { owner = substr($2, 2); arm = "direct" }
$1 ~ /^\(type/ && $2 ~ /^:simdfonyVector\./ {
  sub(/\).*$/, "", $6)
  pack[owner] = $6
}
$1 ~ /^\(type/ && $2 ~ /^:Pack\./ { instance = substr($2, 2) }
$1 == "(at" && $2 ~ /^Pack\./ && instance {
  width[instance] = $3
  instance = ""
}
$1 ~ /^\(call/ && $2 ~ /^loopRead\./ { reads[owner] = 1 }
$1 ~ /^\(call/ && $2 ~ /^laneIndices\./ { lanes[owner] = 1 }
$1 ~ /^\(call/ && $2 ~ /^tailStart\./ { suffix[owner] = 1 }
owner ~ /^blend\./ && $1 == "(ranges" { split($2, level, "."); arm = level[1] }
owner ~ /^blend\./ && $1 ~ /^\(call/ && $2 ~ /^tmp\./ {
  calls[arm] = $2
  hits[arm]++
}
function fail(msg) {
  print "simdLoop " backend " " plan ": " msg > "/dev/stderr"
  failed = 1
}
END {
  if (plan == "Scalar") expected["direct"] = 1
  else {
    expected["scalar"] = 1
    expected["simd128"] = 4
    expected["avx2"] = backend == "c" ? 8 : 4
    expected["avx512"] = backend == "c" ? 16 : 4
  }
  for (a in expected) {
    fn = calls[a]
    if (hits[a] != 1 || width[pack[fn]] != expected[a])
      fail("missing blend " a " -> Pack[" expected[a] "]")
    else if (plan == "Array" ? (!lanes[fn] || reads[fn]) : !reads[fn])
      fail("wrong blend body for " a)
    else if ((tail == "Scalar" && plan == "Fixed") ? (!suffix[fn] || !lanes[fn]) : suffix[fn])
      fail("wrong blend tail for " a)
  }
  for (a in calls) if (!(a in expected)) fail("unexpected blend call: " a)
  exit failed+0
}
