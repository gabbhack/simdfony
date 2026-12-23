import simdfony
let data = [1'f32, 2'f32, 3'f32, 4'f32]
simdMap(F32x4, data, v): v + v
