import simdfony/dispatch, std/syncio

let data = [1'u8, 2'u8, 3'u8]
let host = detectSimd()
echo host.findByte(data, 3'u8)
