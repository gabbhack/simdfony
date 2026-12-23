import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';
const {instance: {exports: sf}} = await WebAssembly.instantiate(await readFile(process.argv[2]));
const data = new Uint8Array(sf.memory.buffer, sf.input(), 129);
for (let key = 0; key < 256; key++) {
  for (let j = 0; j < 64; j++) {
    data[1+j] = (j*7+key) % 256;
    data[65+j] = j%5===0 ? data[1+j] : key;
  }
  for (const ge of [0,1]) {
    let mask = 0n;
    for (let n = 0; n <= 64; n++) {
      assert.equal(BigInt.asUintN(64, sf.compare(n, ge)), mask);
      if (n < 64 && (ge ? data[n+1] >= data[n+65] : data[n+1] === data[n+65])) mask |= 1n << BigInt(n);
    }
  }
}
console.log('SIMD128 comparison checks: 33280');
