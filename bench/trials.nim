## Shared schedule, summary statistics and CSV row format.
type Samples = array[9, float64]

proc report(operation, variant: string, n, offset, rounds: int, samples: var Samples) =
  for i in 1 ..< samples.len:
    let x = samples[i]
    var j = i
    while j > 0 and samples[j - 1] > x:
      samples[j] = samples[j - 1]
      dec j
    samples[j] = x
  echo operation,
    ",",
    variant,
    ",",
    n,
    ",",
    offset,
    ",",
    rounds,
    ",",
    samples[4],
    ",",
    samples[6] - samples[2]

func randomStep(seed: var uint32): uint32 =
  seed = seed * 1664525'u32 + 1013904223'u32
  seed

func trialOrders(seed: var uint32): array[10, array[3, int]] =
  # One warm-up, then all six permutations and one extra balanced cycle.
  # Shuffle trials, not individual slots: each kernel is first/middle/last
  # exactly three times, independently of the generator's low-bit period.
  let permutations = [[0, 1, 2], [1, 2, 0], [2, 0, 1], [0, 2, 1], [2, 1, 0], [1, 0, 2]]
  result = default(array[10, array[3, int]])
  result[0] = permutations[int((randomStep(seed) shr 16) mod 6)]
  for i in 0 ..< 6:
    result[1 + i] = permutations[i]
  let start = 3 * int(randomStep(seed) shr 31)
  for i in 0 ..< 3:
    result[7 + i] = permutations[start + i]
  for i in 1 ..< 9:
    let j = i + int((randomStep(seed) shr 16) mod uint32(10 - i))
    let tmp = result[i]
    result[i] = result[j]
    result[j] = tmp
  # Check the schedule outside the timer, excluding the warm-up.
  for slot in 0 ..< 3:
    var counts = [0, 0, 0]
    for i in 1 .. 9:
      inc counts[result[i][slot]]
    for count in counts:
      if count != 3:
        failedAssertImpl("unbalanced profile schedule")
