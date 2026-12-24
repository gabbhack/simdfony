import simdfony/private/trusted/bytes
var a = default(array[8, byte])
discard rawCompare(addr a[0], addr a[0], 8, 0)
