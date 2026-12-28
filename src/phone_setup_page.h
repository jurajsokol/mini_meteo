#pragma once

constexpr char PHONE_SETUP_PAGE[] = R"HTML(<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Mini Meteo setup</title>
<style>
  :root { color-scheme: light; font: 16px Roboto, system-ui, sans-serif; color: #192a24; background: #f0f3ec; }
  * { box-sizing: border-box; }
  body { margin: 0; padding: 24px 16px; }
  main { max-width: 420px; margin: auto; padding: 24px; background: white; border: 1px solid #d4ddd3; border-radius: 16px; }
  h1 { font-size: 1.6rem; margin: 0 0 16px; }
  h2 { font-size: 1.15rem; margin: 0 0 12px; }
  label { display: block; margin-top: 12px; font-weight: 600; }
  input, select, button { min-height: 44px; font: inherit; border-radius: 8px; }
  input, select { width: 100%; padding: 8px 10px; margin: 4px 0 12px; border: 1px solid #829487; }
  button { padding: 8px 14px; border: 1px solid transparent; color: white; background: #25533e; font-weight: 600; cursor: pointer; }
  button:disabled { opacity: .5; cursor: default; }
  button.secondary { color: #25533e; background: transparent; text-decoration: underline; }
  #status { margin: 0 0 16px; line-height: 1.45; }
  #status.error { color: #a12626; }
  #actions { border-top: 1px solid #d4ddd3; margin-top: 20px; padding-top: 8px; }
  small { display: block; margin-bottom: 12px; color: #4b6054; }
</style>
<main>
  <h1>Mini Meteo setup</h1>
  <p id="status" role="status" aria-live="polite">Opening setup...</p>

  <form id="appearance" hidden>
    <label for="theme">Dashboard theme</label>
    <select id="theme">
      <option value="light">Light</option>
      <option value="dark">Dark</option>
    </select>
    <button id="apply" class="secondary">Save theme</button>
    <small>Saved separately from Wi-Fi and location.</small>
  </form>

  <details id="battery" hidden>
    <summary>Battery estimate</summary>
    <p id="measurement"></p>
    <small>Only calibrate after verifying a full charge, unplugging USB and restarting into setup.
      A low reading can also mean incomplete charging. This adjusts the display only.</small>
    <form id="calibration">
      <button id="full" disabled>Use reading as 100%</button>
      <button id="restore" class="secondary">Restore default</button>
    </form>
  </details>

  <form id="cloud" hidden>
    <h2>Cloud sync</h2>
    <small id="cloudStatus"></small>
    <button id="pair" value="pair">Pair with saved Wi-Fi</button>
    <button id="disable" class="secondary" value="disable">Turn off sync</button>
  </form>

  <form id="wifi" hidden>
    <h2>Home Wi-Fi</h2>
    <label for="ssid">2.4 GHz network name</label>
    <input id="ssid" name="ssid" required maxlength="32" autocapitalize="off" autocorrect="off" spellcheck="false">
    <label for="password">Wi-Fi password</label>
    <input id="password" name="password" type="password" maxlength="64" autocomplete="off">
    <small>For an open network, leave the password blank.</small>
    <button id="connect">Connect</button>
  </form>

  <section id="town" hidden>
    <h2>Weather location</h2>
    <form id="search">
      <label for="query">Town name</label>
      <input id="query" name="name" type="search" required minlength="2" maxlength="60" autocomplete="off">
      <button id="find">Search</button>
    </form>
    <form id="selection" hidden>
      <label for="matches">Matching towns</label>
      <select id="matches" required></select>
      <label for="label">Name on the display</label>
      <input id="label" required maxlength="12" pattern="[\x20-\x7e]+" aria-describedby="label-help">
      <small id="label-help">Up to 12 characters, without accents.</small>
      <label id="pairOption" hidden><input type="checkbox" id="pairOnSave" style="width:auto;min-height:auto"> Pair with Mini Meteo after saving</label>
      <button id="save">Save setup</button>
    </form>
  </section>

  <div id="actions" hidden>
    <button id="change" class="secondary" type="button" hidden>Change Wi-Fi</button>
    <button id="cancel" class="secondary" type="button">Exit setup</button>
  </div>
</main>
<script>
  const element = id => document.getElementById(id);
  const statusLine = element('status');
  const reconnectHelp = 'If the page loses its connection, rejoin the Mini Meteo hotspot and reload this address.';
  let towns = [];

  function message(text, error = false) {
    statusLine.textContent = text;
    statusLine.classList.toggle('error', error);
  }

  async function request(path, data, timeout = 25000) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeout);
    try {
      const options = {cache: 'no-store', signal: controller.signal};
      if (data) {
        options.method = 'POST';
        options.headers = {'X-Meteo-Setup': '1'};
        options.body = new URLSearchParams(data);
      }
      const reply = await fetch(path, options);
      const body = await reply.text();
      if (!reply.ok) throw new Error(body);
      return body;
    } catch (error) {
      if (error.name === 'AbortError' || error instanceof TypeError) {
        throw new Error(reconnectHelp);
      }
      throw error;
    } finally {
      clearTimeout(timer);
    }
  }

  function show(stage) {
    element('appearance').hidden = !['wifi', 'failed', 'town'].includes(stage);
    element('cloud').hidden = element('appearance').hidden;
    element('battery').hidden = element('appearance').hidden;
    element('wifi').hidden = stage !== 'wifi' && stage !== 'failed';
    element('town').hidden = stage !== 'town';
    element('change').hidden = stage !== 'town';
    element('actions').hidden = stage === 'saved' || stage === 'cancelled';
    if (stage === 'failed') message('Mini Meteo could not join that network. Check the name and password.', true);
    if (stage === 'wifi') message('Connect Mini Meteo to your home network.');
    if (stage === 'testing') message('Testing Wi-Fi. Stay connected to the Mini Meteo hotspot.');
    if (stage === 'town') message('Wi-Fi connected. Search for your town.');
    if (stage === 'saved') message('Settings saved. The hotspot will close and Mini Meteo will show the weather.');
    if (stage === 'cancelled') message('Setup closed. You can return to your normal Wi-Fi.');
  }

  async function waitForWifi() {
    show('testing');
    const deadline = Date.now() + 23000;
    while (Date.now() < deadline) {
      await new Promise(resolve => setTimeout(resolve, 800));
      let stage;
      try {
        stage = await request('/state', null, 2500);
      } catch {
        continue;
      }
      if (stage !== 'testing') {
        show(stage);
        return;
      }
    }
    message(reconnectHelp, true);
  }

  function onSubmit(id, button, submit) {
    element(id).addEventListener('submit', async event => {
      event.preventDefault();
      element(button).disabled = true;
      element('cancel').disabled = true;
      try {
        await submit();
      } catch (error) {
        message(error.message, true);
      } finally {
        element(button).disabled = false;
        element('cancel').disabled = false;
      }
    });
  }

  function showBattery(data) {
    const {voltage, full, canSet} = JSON.parse(data);
    element('measurement').textContent =
      'Startup reading ' + voltage.toFixed(3) + ' V · Full reference ' + full.toFixed(3) + ' V' +
      (canSet ? '' : '. Outside the 3.90–4.25 V calibration range.');
    element('full').disabled = !canSet;
  }

  element('calibration').addEventListener('submit', async event => {
    event.preventDefault();
    const reset = event.submitter === element('restore');
    if (!reset && !confirm('Have you verified a full charge and restarted with USB disconnected?')) return;
    try {
      showBattery(await request('/battery', {action: reset ? 'reset' : 'full'}));
      message('Battery reference saved. Exit setup to see the estimate.');
    } catch (error) {
      message(error.message, true);
    }
  });
  request('/battery', null, 6000).then(showBattery).catch(error => {
    element('measurement').textContent = error.message;
  });

  function pairingHelp() {
    show('saved');
    message('Return to your normal Wi-Fi. Enter the code on the station in the Mini Meteo app within five minutes.');
  }
  async function cloudState() {
    const state = JSON.parse(await request('/cloud'));
    element('cloudStatus').textContent = !state.available ? 'Cloud is unavailable in this build.' :
      state.enabled ? 'Sync enabled. Turning it off forgets the local credential.' :
      state.configured ? 'Sync off. Pair to upload each reading.' : 'Optional. Pair when saving your location.';
    element('pair').hidden = !state.available || !state.configured;
    element('pair').textContent = state.enabled ? 'Pair again' : 'Pair with saved Wi-Fi';
    element('disable').hidden = !state.enabled;
    element('pairOption').hidden = !state.available || state.enabled;
  }
  cloudState().catch(e => message(e.message, true));
  element('cloud').addEventListener('submit', async event => {
    event.preventDefault();
    const action = event.submitter.value;
    if (action === 'disable' && !confirm('Forget the device token? You will need to pair again.')) return;
    try {
      await request('/cloud', {action});
      if (action === 'pair') pairingHelp();
      else await cloudState();
    } catch (e) { message(e.message, true); }
  });

  onSubmit('appearance', 'apply', async () => {
    message(await request('/theme', {theme: element('theme').value}));
  });

  onSubmit('wifi', 'connect', async () => {
    message('Sending Wi-Fi settings...');
    await request('/wifi', {ssid: element('ssid').value, password: element('password').value});
    element('password').value = '';
    await waitForWifi();
  });

  function suggestLabel() {
    const town = towns[element('matches').selectedIndex];
    element('label').value = town.name.normalize('NFD').replace(/[\u0300-\u036f]/g, '')
      .replace(/[^\x20-\x7e]/g, '').trim().slice(0, 12);
  }
  element('matches').addEventListener('change', suggestLabel);

  onSubmit('search', 'find', async () => {
    element('selection').hidden = true;
    message('Searching for towns...');
    const response = JSON.parse(await request('/towns', {name: element('query').value}));
    towns = (response.results || []).filter(town => town.name && Number.isFinite(town.latitude) &&
      Number.isFinite(town.longitude));
    if (!towns.length) {
      message('No towns found. Try a nearby town or add the country name.', true);
      return;
    }
    const matches = element('matches');
    matches.replaceChildren();
    for (const town of towns) {
      const option = document.createElement('option');
      option.textContent = [town.name, town.admin1, town.country].filter(Boolean).join(', ');
      matches.append(option);
    }
    suggestLabel();
    element('selection').hidden = false;
    message('Choose the matching town and save.');
  });

  onSubmit('selection', 'save', async () => {
    const town = towns[element('matches').selectedIndex];
    const pair = element('pairOnSave').checked;
    await request('/save', {pair: pair ? '1' : '0', label: element('label').value, latitude: town.latitude, longitude: town.longitude});
    if (pair) pairingHelp(); else show('saved');
  });

  element('change').addEventListener('click', () => {
    element('selection').hidden = true;
    show('wifi');
  });
  element('cancel').addEventListener('click', async () => {
    try {
      await request('/cancel', {});
      show('cancelled');
    } catch (error) {
      message(error.message, true);
    }
  });
  Promise.all([request('/state', null, 4000), request('/theme', null, 4000)]).then(([stage, theme]) => {
    element('theme').value = theme;
    if (stage === 'testing') return waitForWifi();
    show(stage);
  }).catch(error => message(error.message, true));
</script>
</html>
)HTML";
