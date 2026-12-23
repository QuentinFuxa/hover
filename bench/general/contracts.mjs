import { readFile } from 'node:fs/promises'
import assert from 'node:assert/strict'

async function read(path) {
  return (await readFile(path, 'utf8'))
    .trim()
    .split('\n')
    .map((line) => JSON.parse(line))
}
const expected = await read(new URL('./commands.jsonl', import.meta.url))
const actual = await read(process.argv[2])
assert.equal(actual.length, expected.length)
let count = 0
for (const [i, row] of expected.entries()) {
  assert.deepEqual(actual[i], row, 'Tool translation changed for ' + row.id)
  count += row.commands.length
}
console.log(count + ' tool calls checked against HoloTools across ' + actual.length + ' recordings')
