const fs = require("node:fs");
const assert = require("node:assert/strict");
const lines = [];
const wasm = new WebAssembly.Instance(new WebAssembly.Module(fs.readFileSync(process.argv[2])), {
  env: {capture(offset, length) {
    lines.push(Buffer.from(wasm.exports.memory.buffer, offset, length).toString("ascii"));
  }}
});
assert.equal(wasm.exports.test(), 0, "failed check at test.c line");
assert.deepEqual(lines, [
  "stalled:2:101", "stalled:3:205", "stalled:2:101", "stall_cleared:2:101",
  "stall_cleared:3:205", "stalled:3:205", "stall_cleared:3:205", "stalled:3:4294967295"
].map(line => line + "\r\n"));
process.stdout.write(lines.join(""));
