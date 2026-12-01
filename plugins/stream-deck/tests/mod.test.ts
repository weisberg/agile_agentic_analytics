import { expect, mock, test } from 'claude-code/testing'

function prepare(on, options = {}) {
  const clock = mock.clock(on)
  const fills = [], fillModes = [], aborts = [], calls = [], toasts = [], logs = []
  let sid = 'session-a'
  let pending = options.actions || []
  const snapshot = { connected: true, simulation: false, page: 'Build', selected: sid,
    sessions: [{ session_id: sid, project: 'project-a', status: 'working' }], pending: {} }
  on('session.start', () => ({ cwd: '/work' }))
  on('session.end', () => ({ sessionId: sid }))
  on('command.register', () => ({ value: undefined }))
  on('session.id', () => ({ value: sid }))
  on('session.cwd', () => ({ value: '/work/project-a' }))
  on('session.usage', () => ({ value: { context: { percent: 45 }, rateLimits: [], cost: { usd: 2.5 } } }))
  on('prompt.read', () => ({ value: { text: options.draft || '', cursor: 0 } }))
  on('prompt.fill', ($, e) => { fills.push(e.text); fillModes.push(e.mode); return { isFilled: true } })
  on('turn.abort', ($, e) => { aborts.push(e.turnId); return { value: undefined } })
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  on('turn.complete', () => ({ text: '' }))
  on('ui.toast', ($, e) => { toasts.push(e.text); return { value: undefined } })
  on('ui.log', ($, e) => { logs.push(e.text); return { value: undefined } })
  on('ui.render', () => ({ type: 'Text', props: {}, children: ['Other mod'] }))
  on('process.run', ($, e) => {
    calls.push(e.argv)
    if (options.offline) return { value: { exitCode: 1, stdout: JSON.stringify({ ok: false, error: 'offline' }), stderr: '' } }
    let reply = { ok: true, ...snapshot }
    if (e.argv[1] === 'rpc') {
      const request = JSON.parse(e.argv[2])
      if (request.op === 'exchange') {
        if (options.switchDuringExchange) sid = 'session-b'
        reply = { ok: true, status: snapshot, actions: pending }; pending = []
      }
    }
    return { value: { exitCode: 0, stdout: JSON.stringify(reply), stderr: '' } }
  })
  return { clock, fills, fillModes, aborts, calls, toasts, logs, setId: value => { sid = value } }
}
const START = { surface: 'terminal', isInteractive: true, cwd: '/work' }

test('physical workflow fills the selected session draft using the real Mods API', async ($, on) => {
  const f = prepare(on, { actions: [{ kind: 'fill', text: 'Review our diff', session_id: 'session-a' }] })
  await $.session.start(START)
  await f.clock.advance(750)
  expect(f.fills).toEqual(['Review our diff'])
  expect(f.fillModes).toEqual(['append'])
  expect(f.calls[0][0].endsWith('/bin/stream-deck')).toBe(true)
  expect(JSON.parse(f.calls[0][2]).usage).toEqual({ context: 45, cost: 2.5 })
})

test('an existing draft is preserved', async ($, on) => {
  const f = prepare(on, { draft: 'My unfinished request', actions: [{ kind: 'fill', text: 'New prompt', session_id: 'session-a' }] })
  await $.session.start(START)
  await f.clock.advance(750)
  expect(f.fills).toEqual([])
  expect(f.toasts.length).toBe(1)
})

test('whitespace in an existing draft is preserved', async ($, on) => {
  const f = prepare(on, { draft: '   ', actions: [{ kind: 'fill', text: 'New prompt', session_id: 'session-a' }] })
  await $.session.start(START)
  await f.clock.advance(750)
  expect(f.fills).toEqual([])
})

test('a command for another session is ignored', async ($, on) => {
  const f = prepare(on, { actions: [{ kind: 'fill', text: 'Wrong target', session_id: 'session-b' }] })
  await $.session.start(START)
  await f.clock.advance(750)
  expect(f.fills).toEqual([])
})

test('stop targets the main turn even when a subagent starts', async ($, on) => {
  const f = prepare(on, { actions: [{ kind: 'abort', session_id: 'session-a', turn_id: 'main-turn' }] })
  await $.session.start(START)
  await $.turn.start({ turnId: 'main-turn', prompt: 'work' })
  await $.turn.start({ turnId: 'agent-turn', prompt: 'subtask', agentId: 'agent-1' })
  await $.turn.complete({ turnId: 'agent-turn', answer: '', durationMs: 1, isAborted: false, usage: null, agentId: 'agent-1' })
  await f.clock.advance(750)
  expect(f.aborts).toEqual(['main-turn'])
})

test('clear or resume refreshes the session id on the next timer', async ($, on) => {
  const f = prepare(on)
  await $.session.start(START)
  await $.session.end({ sessionId: 'session-a', reason: 'clear', resume: null })
  f.setId('session-b')
  await f.clock.advance(750)
  const request = JSON.parse(f.calls[f.calls.length - 1][2])
  expect(request.session_id).toBe('session-b')
})

test('a session switch while RPC is in flight drops its old-session action', async ($, on) => {
  const f = prepare(on, { switchDuringExchange: true, actions: [{ kind: 'fill', text: 'Old session', session_id: 'session-a' }] })
  await $.session.start(START)
  await f.clock.advance(750)
  expect(f.fills).toEqual([])
})

test('a queued stop cannot abort a later turn', async ($, on) => {
  const f = prepare(on, { actions: [{ kind: 'abort', session_id: 'session-a', turn_id: 'old-turn' }] })
  await $.session.start(START)
  await $.turn.start({ turnId: 'new-turn', prompt: 'new work' })
  await f.clock.advance(750)
  expect(f.aborts).toEqual([])
})

test('offline bridge reports once and lets the session continue', async ($, on) => {
  const f = prepare(on, { offline: true })
  await $.session.start(START)
  await f.clock.advance(1500)
  expect(f.logs.length).toBe(1)
})

test('connect accepts only supported flags and never invokes a shell', async ($, on) => {
  const f = prepare(on)
  const result = await $.command.run({ command: 'deck-connect', args: '--serial x;touch /tmp/no' })
  expect(result.text.startsWith('Usage:')).toBe(true)
  expect(f.calls).toEqual([])
})

test('the status band composes with other mods', async ($, on) => {
  const f = prepare(on)
  await $.session.start(START)
  await f.clock.advance(750)
  const ui = await $.ui.mount({ plugin: 'stream-deck', component: 'AbovePrompt', props: {}, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: 'Other mod' })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /Deck USB/ })).toBeDefined()
})
