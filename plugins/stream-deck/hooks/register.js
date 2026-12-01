// Claude Code Mods entry point. No Node imports, SDK, package manager, or bundler.
// All host access uses the public Mods API; native USB lives in the bundled helper.
  let timer;
  let polling = false;
  let turnId = null;
  let generation = 0;
  let snapshot = null;
  let lastError = '';

  async function executable($) {
    return $.plugin.root + '/bin/stream-deck';
  }
  async function call($, args) {
    const result = await $.process.run([await executable($), ...args], { timeoutMs: 2500 });
    let value;
    try { value = JSON.parse(result.stdout); } catch { throw new Error(result.stderr || 'Invalid bridge response'); }
    if (!value.ok) throw new Error(value.error || 'Bridge request failed');
    return value;
  }
  async function warn($, error) {
    const text = String(error.message || error);
    if (text !== lastError) { lastError = text; await $.ui.log('Stream Deck: ' + text); }
  }
  async function notify($, event) {
    try {
      await call($, ['rpc', JSON.stringify({ op: 'event', event, mod: true,
        session_id: await $.session.id(), cwd: await $.session.cwd(), turn_id: turnId })]);
    } catch { /* An absent bridge must never interfere with the Claude turn. */ }
  }
  async function exchange($, event) {
    const beganInGeneration = generation;
    const usage = await $.session.usage();
    const message = {
      op: 'exchange', session_id: await $.session.id(), cwd: await $.session.cwd(),
      mod: true, event, turn_id: turnId,
      usage: { context: usage.context?.percent ?? -1, cost: usage.cost?.usd ?? 0 },
    };
    const result = await call($, ['rpc', JSON.stringify(message)]);
    snapshot = result.status;
    lastError = '';
    for (const action of result.actions || []) {
      if (beganInGeneration !== generation || action.session_id !== message.session_id ||
        await $.session.id() !== message.session_id) continue;
      if (action.kind === 'fill') {
        // Refuse to overwrite an existing draft or inject under a dialog.
        const draft = await $.prompt.read();
        if (draft.text.length) { await $.ui.toast('Stream Deck: keep or clear your existing draft first.'); continue; }
        if (beganInGeneration !== generation || await $.session.id() !== message.session_id) continue;
        // Append is essential: typing can race the asynchronous empty read.
        const filled = await $.prompt.fill({ text: action.text, mode: 'append' });
        if (!filled.isFilled) await $.ui.toast('Stream Deck: prompt is unavailable; press again when the dialog closes.');
      } else if (action.kind === 'abort' && turnId && action.turn_id === turnId) {
        await $.turn.abort({ turnId: action.turn_id });
      }
    }
    $.ui.invalidate('ui.render');
  }
  async function poll($) {
    if (polling) return;
    polling = true;
    try { await exchange($); } catch (error) { snapshot = null; await warn($, error); }
    finally { polling = false; }
  }

export function register(on) {
  on('session.start', async ($, e, next) => {
    if (timer) timer.cancel();
    timer = $.clock.every(750, async () => poll($));
    for (const spec of [
      { name: 'deck-connect', description: 'Start the direct USB Stream Deck bridge', argumentHint: '[--permissions] [--serial SERIAL]' },
      { name: 'deck-status', description: 'Show Stream Deck sessions and USB status' },
      { name: 'deck-focus', description: 'Select this Claude session on the Stream Deck' },
      { name: 'deck-disconnect', description: 'Stop the Stream Deck bridge and release USB' },
    ]) await $.command.register({ ...spec, immediate: true });
    return next(e);
  }).catch(($, e, next) => next.called ? undefined : next(e));

  on('command.run', { command: 'deck-connect' }, async ($, e) => {
    const words = (e.args || '').trim().split(/\s+/).filter(Boolean);
    // Only native flags, passed as argv. Never interpolate a shell command.
    for (let i = 0; i < words.length; i++) {
      if (words[i] === '--permissions') continue;
      if (words[i] === '--serial' && words[i + 1] && /^[\w-]{1,64}$/.test(words[i + 1])) { i++; continue; }
      return { text: 'Usage: /deck-connect [--permissions] [--serial SERIAL]' };
    }
    try {
      await call($, ['start', ...words]);
      await poll($);
      const selected = await call($, ['rpc', JSON.stringify({ op: 'select', session_id: await $.session.id() })]);
      snapshot = selected;
      return { text: 'Stream Deck bridge started. ' + (snapshot.error || 'USB connected.') + ' Workflow keys fill drafts; press Enter to submit.' };
    } catch (error) { return { text: 'Stream Deck: ' + error.message }; }
  });
  on('command.run', { command: 'deck-status' }, async ($) => {
    try { return { text: JSON.stringify(await call($, ['status']), null, 2) }; }
    catch (error) { return { text: 'Stream Deck: ' + error.message }; }
  });
  on('command.run', { command: 'deck-focus' }, async ($) => {
    try {
      await poll($);
      snapshot = await call($, ['rpc', JSON.stringify({ op: 'select', session_id: await $.session.id() })]);
      return { text: 'Stream Deck selected this session.' };
    } catch (error) { return { text: 'Stream Deck: ' + error.message }; }
  });
  on('command.run', { command: 'deck-disconnect' }, async ($) => {
    try { await call($, ['stop']); snapshot = null; return { text: 'Stream Deck bridge stopped.' }; }
    catch (error) { return { text: 'Stream Deck: ' + error.message }; }
  });
  on('turn.start', async ($, e, next) => {
    if (!e.agentId) { turnId = e.turnId; await notify($, 'UserPromptSubmit'); }
    return next(e);
  });
  on('turn.complete', async ($, e, next) => {
    if (e.turnId === turnId) {
      turnId = null;
      if (e.isAborted) await notify($, 'Stop');
    }
    return next(e);
  });
  on('session.end', async ($, e, next) => {
    // /clear and /resume also emit session.end without another session.start.
    // Keep the timer: each exchange obtains the current session id afresh.
    turnId = null;
    generation++;
    try { await call($, ['rpc', JSON.stringify({ op: 'event', event: 'SessionEnd', session_id: e.sessionId })]); }
    catch { /* Bridge unavailable: native dialogs and session shutdown continue. */ }
    return next(e);
  });
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const other = await next(e);
    if (!snapshot) return other;
    const { Box, Text } = $.ui.resolve(e);
    const s = snapshot.sessions.find(item => item.session_id === snapshot.selected);
    const title = snapshot.simulation ? 'SIMULATED' : snapshot.connected ? 'USB' : 'offline';
    return Box({ flexDirection: 'column', children: [
      ...(other ? [other] : []),
      Text({ dimColor: true, children: ['Deck ' + title + ' · ' + (s?.project || 'no session') +
        ' · ' + (s?.status || 'idle') + ' · ' + snapshot.page +
        (snapshot.pending?.id ? ' · physical permission pending' : '')] }),
    ] });
  });
}
