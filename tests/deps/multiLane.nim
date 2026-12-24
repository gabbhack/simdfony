# Keep this pair of imports in its own client scope.
import simdfony/multiversion, simdfony/vectors

func multiLaneValue*[T: multiversion.Lane](x: T): T =
  vectors.Pack[1, T].splat(x)[0]
