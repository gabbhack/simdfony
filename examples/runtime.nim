import simdfony/dispatch, std/syncio

let data = [1'u8, 2'u8, 3'u8]
let host = detectSimd()
echo findByte(host, data, 3'u8)
