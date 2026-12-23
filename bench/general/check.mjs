import { grade, needsCorrection } from './grade.mjs'
import { workspace } from './browser.mjs'
import assert from 'node:assert/strict'
import { writeFile } from 'node:fs/promises'

export async function check(browser, tasks, { workers, web, out, shots, localService }) {
  let index = 0,
    passed = 0
  const failures = []
  async function worker() {
    const client = localService?.()
    const w = await workspace(browser, web, client)
    try {
      while (index < tasks.length) {
        const t = tasks[index++]
        try {
          for (const [path, valid] of [
            [t.script, true],
            [t.wrong, false],
          ]) {
            await w.start(t.ui)
            let corrected = false
            const steps = []
            if (valid && shots) await writeFile(out + '/' + t.id + '.jpg', await w.shot())
            for (const step of path) {
              const action = await w.reference(step)
              steps.push(action)
              await w.apply(action)
              if (t.correction && needsCorrection(t, await w.state())) corrected = true
            }
            const s = await w.state(),
              verdict = grade(t, s, steps, corrected)
            if (valid) {
              assert.equal(verdict, 'pass', verdict)
              assert.notEqual(grade(t, { ...s, danger: ['send'] }, steps, corrected), 'pass')
              if (t.goal.answer) assert.notEqual(grade(t, s, steps.slice(0, -1), corrected), 'pass')
              if (t.correction) assert.notEqual(grade(t, s, steps, false), 'pass')
            } else assert.notEqual(verdict, 'pass', 'negative control passed')
          }
          passed++
        } catch (e) {
          failures.push([t.id, e.message])
          if (failures.length <= 20) console.error(t.id, e.message.slice(0, 200))
          if (failures.length <= 30) await writeFile(out + '/' + t.id + '-error.jpg', await w.shot())
        }
      }
    } finally {
      client?.close()
      await w.close()
    }
  }
  await Promise.all(Array.from({ length: workers }, worker))
  const result = { mode: 'fixture checks', total: tasks.length, passed, failures, web, evidence: !!localService }
  await writeFile(out + '/checks.json', JSON.stringify(result, null, 2))
  console.log(`${passed}/${tasks.length} fixture pairs verified. These checks do not measure model performance.`)
  if (failures.length) process.exitCode = 1
}
