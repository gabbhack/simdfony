# Resolve actual calls in both wrappers through simdfonyVector to Pack[N, float32].
# Symbol numbers and type IDs are opaque. Array bodies have the same aliases:
# they identify the ISA entry, not the instructions selected by the compiler.
$1 ~ /^\((func|proc)/ { owner = substr($2, 2); split(owner, name, "."); kernel = name[1]; arm = "direct" }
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
$1 ~ /^\(call/ && $2 ~ /^mutablePacks\./ { bound[owner] = 1 }
$1 ~ /^\(call/ && $2 ~ /^outputBlocks\./ { blocks[owner] = 1 }
$1 ~ /^\(call/ && $2 ~ /^laneIndices\./ { lanes[owner] = 1 }
$1 ~ /^\(call/ && $2 ~ /^tailStart\./ { suffix[owner] = 1 }
kernel == "blend" || kernel == "affine" {
  if ($1 == "(ranges") { split($2, level, "."); arm = level[1] }
  if ($1 ~ /^\(call/ && $2 ~ /^tmp\./) {
    calls[kernel,arm] = $2
    hits[kernel,arm]++
    seen[arm] = 1
  }
}
function fail(msg) {
  print "simdLoop " backend " " plan ": " msg > "/dev/stderr"
  failed = 1
}
function check(k,   a,fn,scalarTail) {
  scalarTail = tail == "Scalar" && plan != "Array"
  for (a in expected) {
    fn = calls[k,a]
    if (hits[k,a] != 1 || width[pack[fn]] != expected[a])
      fail("missing " k " " a " -> Pack[" expected[a] "]")
    else if (scalarTail ? (!suffix[fn] || !lanes[fn]) : suffix[fn])
      fail("wrong " k " tail for " a)
    else if (plan == "Array") {
      if (!lanes[fn] || reads[fn] || blocks[fn] || bound[fn]) fail("wrong " k " array body for " a)
    } else if (k == "affine" && !scalarTail) {
      if (!bound[fn] || blocks[fn] || reads[fn]) fail("wrong affine padded body for " a)
    } else if (!blocks[fn] || !reads[fn] || bound[fn]) fail("wrong " k " indexed body for " a)
  }
}
END {
  if (plan == "Scalar") expected["direct"] = 1
  else {
    expected["scalar"] = 1
    expected["simd128"] = 4
    expected["avx2"] = backend == "c" ? 8 : 4
    expected["avx512"] = backend == "c" ? 16 : 4
  }
  check("blend")
  check("affine")
  for (a in seen) if (!(a in expected)) fail("unexpected dispatch arm: " a)
  exit failed+0
}
