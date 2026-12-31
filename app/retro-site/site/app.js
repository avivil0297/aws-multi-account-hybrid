// 16-BIT PLAYGROUND - web tier (browser). Multi-system: NES, SNES, GB/GBC, GBA, DS, N64, PS1, PSP.
// - ROM is read locally, hashed (SHA-256) and played from a blob: URL; it never leaves the browser.
// - API (/api/*) adds players, play-time stats and cloud saves (RDS + EFS on the server side).
// - If the API is unreachable (e.g. CloudFront failed over to the DR static site), the page
//   switches to offline mode and local play keeps working.

(function () {
  "use strict";

  // EmulatorJS (emulator frontend + cores) always at a fixed version, never a moving channel
  // like "stable" or "nightly": a third party must not be able to change the site under us.
  const EJS_CDN = "https://cdn.emulatorjs.org/4.2.3/data/"; // every system except PSP
  // PSP: EmulatorJS 4.3 snapshot served by this site (newer PPSSPP core). Why and what is in
  // it: site/vendor/emulatorjs-4.3-nightly-2026-12-13/README.md
  const EJS_PSP = new URL("/vendor/emulatorjs-4.3-nightly-2026-12-13/", location.origin).href;
  const MB = 1024 * 1024;
  // key = EmulatorJS system name (also what the API stores). maxMB = sanity limit per system.
  // data = EmulatorJS build for this system (default EJS_CDN).
  const SYSTEMS = {
    nes:  { label: "NES",         exts: [".nes"],                         maxMB: 4 },
    snes: { label: "SNES",        exts: [".sfc", ".smc"],                 maxMB: 16 },
    gb:   { label: "Game Boy",    exts: [".gb", ".gbc"],                  maxMB: 8 },
    gba:  { label: "GBA",         exts: [".gba"],                         maxMB: 32 },
    nds:  { label: "DS",          exts: [".nds"],                         maxMB: 512 },
    n64:  { label: "N64",         exts: [".n64", ".z64", ".v64"],         maxMB: 64 },
    psx:  { label: "PS1",         exts: [".chd", ".pbp", ".bin"],         maxMB: 1024 },
    // PSP was slow because of the 4.2.3 core: it asks for desktop OpenGL, which a browser does
    // not have, so PPSSPP fell back to its software renderer (the PSP GPU drawn by the CPU):
    // 28-44% of real speed with any core option. The 4.3 core draws with WebGL 2: 100% speed
    // at 60 FPS on the same PC and game (measured 2026-12-13, i5-9400F + GTX 1650 SUPER).
    // The core's defaults are right. Only one EmulatorJS option changes:
    //   vsync "disabled": the core paces itself to 60 FPS. With vsync on it waits for the
    //   browser's display timer and the game runs at ~60% speed (measured in gameplay).
    psp:  { label: "PSP", note: "experimental", exts: [".iso", ".cso", ".pbp"], maxMB: 2048, threads: true,
            data: EJS_PSP, coreOptions: { vsync: "disabled" } },
  };
  const ARCHIVES = [".zip", ".7z"]; // any system: the user picks which one
  const MAX_SAVE_BYTES = 32 * MB;   // same limit as the API (server.js)
  const FULL_HASH_MAX = 64 * MB;    // bigger files get a fingerprint hash (see romId)
  const HEARTBEAT_MS = 60 * 1000;
  const LS_PLAYER = "retro.player";
  const LS_LANG = "retro.lang";

  // ---------- i18n ----------
  const T = {
    he: {
      navBoard: "טבלת שיאים", navControls: "שליטה",
      offline: "מצב גיבוי: אפשר לשחק, אבל שמירות בענן וטבלת השיאים לא זמינות כרגע.",
      heroA: "שחקו בקלאסיקות של פעם", heroB: "ישר מהדפדפן",
      lead: "בלי התקנה. המשחק רץ אצלכם במחשב, והשמירות נשמרות בענן.",
      systems: "מערכות נתמכות",
      pickNick: "בחרו כינוי לשחקן:", join: "הצטרפות", hello: "שלום,",
      joinWhy: "כדי לשמור משחקים בענן ולהופיע בטבלת השיאים.", cloudOn: "שמירה בענן פעילה",
      insert: "הכניסו מחסנית", dragHint: "גררו לכאן קובץ משחק", or: "או", choose: "בחרו קובץ",
      romLocal: "קובץ המשחק נטען רק בדפדפן שלכם ולא עולה לשרת.",
      foundSave: "נמצאה שמירה בענן", resume: "המשך מהשמירה", fresh: "התחלה מחדש",
      waiting: "ממתין למחסנית…", eject: "⏏ החלפת משחק", nowPlaying: "משחק עכשיו: ",
      boardTitle: "טבלת שיאים", boardEmpty: "עוד אין נתונים. תהיו הראשונים!",
      topPlayers: "השחקנים הכי פעילים", topGames: "המשחקים הכי פופולריים",
      controlsTitle: "שליטה (ברירת מחדל)",
      move: "תנועה (D-Pad)", action: "כפתורי פעולה", shoulders: "כתפיים", menu: "תפריט",
      controlsHint: "שמירה בענן: כפתור Save State בתפריט האמולטור. מקשים ושלט אפשר להגדיר דרך ⚙.",
      legal: "האתר לא מספק קבצי משחקים. השתמשו רק בקבצים שיש לכם זכות חוקית להשתמש בהם.",
      badType: "סוג קובץ לא נתמך. בחרו מערכת ובדקו את סיומת הקובץ.",
      tooBig: "הקובץ גדול מדי בשביל המערכת הזאת.",
      system: "מערכת:", auto: "זיהוי אוטומטי לפי הקובץ",
      needSystem: "קובץ .zip או .7z: בחרו קודם את המערכת מהרשימה.",
      pspNoThreads: "PSP דורש דפדפן שתומך ב-SharedArrayBuffer (Chrome / Edge / Firefox עדכני).",
      hashing: "מכין את המשחק…", saveTooBig: "השמירה גדולה מדי לשמירה בענן",
      loadFail: "טעינת האמולטור נכשלה. בדקו את החיבור לאינטרנט.",
      saved: "נשמר בענן ✔", saveFail: "השמירה בענן נכשלה", nickBad: "כינוי של 2–20 אותיות או ספרות",
      savedAt: "נשמר לאחרונה: ", lang: "EN",
      session: "סשן", sessions: "סשנים", player: "שחקן", players: "שחקנים",
    },
    en: {
      navBoard: "Leaderboard", navControls: "Controls",
      offline: "Backup mode: you can play, but cloud saves and the leaderboard are unavailable right now.",
      heroA: "Play retro classics", heroB: "right in your browser",
      lead: "No install. The game runs on your machine; your saves live in the cloud.",
      systems: "Supported systems",
      pickNick: "Pick a player nickname:", join: "Join", hello: "Hi,",
      joinWhy: "To save games in the cloud and appear on the leaderboard.", cloudOn: "Cloud saves on",
      insert: "Insert a cartridge", dragHint: "Drop a game file here", or: "or", choose: "Choose file",
      romLocal: "The game file is loaded in your browser only and is never uploaded.",
      foundSave: "Cloud save found", resume: "Continue from save", fresh: "Start fresh",
      waiting: "Waiting for a cartridge…", eject: "⏏ Change game", nowPlaying: "Now playing: ",
      boardTitle: "Leaderboard", boardEmpty: "No data yet. Be the first!",
      topPlayers: "Most active players", topGames: "Most popular games",
      controlsTitle: "Controls (default)",
      move: "Move (D-Pad)", action: "Action buttons", shoulders: "Shoulders", menu: "Menu",
      controlsHint: "Cloud save: use Save State in the emulator menu. Remap keys or add a gamepad via ⚙.",
      legal: "This site does not provide game files. Only use files you have the legal right to use.",
      badType: "Unsupported file type. Pick a system and check the file extension.",
      tooBig: "File is too large for this system.",
      system: "System:", auto: "Auto-detect from the file",
      needSystem: ".zip or .7z file: pick the system from the list first.",
      pspNoThreads: "PSP needs a browser with SharedArrayBuffer (recent Chrome / Edge / Firefox).",
      hashing: "Preparing the game…", saveTooBig: "Save is too big for the cloud",
      loadFail: "Failed to load the emulator. Check your connection.",
      saved: "Saved to cloud ✔", saveFail: "Cloud save failed", nickBad: "Nickname: 2–20 letters or digits",
      savedAt: "Last saved: ", lang: "עב",
      session: "session", sessions: "sessions", player: "player", players: "players",
    },
  };

  let lang = "he";
  const t = (k) => (T[lang] && T[lang][k]) || T.he[k] || k;

  function applyLang(l) {
    lang = T[l] ? l : "en";
    document.documentElement.lang = lang;
    document.documentElement.dir = lang === "he" ? "rtl" : "ltr";
    document.querySelectorAll("[data-i18n]").forEach((el) => { el.textContent = t(el.dataset.i18n); });
    $("lang-toggle").textContent = t("lang");
    if (currentTitle) $("now-playing").textContent = t("nowPlaying") + currentTitle;
    $("system-select").options[0].textContent = t("auto");
    $("systems").setAttribute("aria-label", t("systems"));
    renderBoard(lastBoard);
  }

  // ---------- helpers ----------
  const $ = (id) => document.getElementById(id);
  let online = true;
  let player = null;
  let currentTitle = null;
  let lastBoard = null;

  function store(key, val) {
    try { val === null ? localStorage.removeItem(key) : localStorage.setItem(key, val); } catch (e) { /* storage blocked */ }
  }
  function load(key) {
    try { return localStorage.getItem(key); } catch (e) { return null; }
  }

  // kind: "ok" (green frame) / "err" (red frame) / none (yellow)
  function toast(msg, kind) {
    const el = $("toast");
    el.textContent = msg;
    el.classList.remove("ok", "err");
    if (kind) el.classList.add(kind);
    el.classList.add("show");
    clearTimeout(toast._t);
    toast._t = setTimeout(() => el.classList.remove("show"), 2500);
  }

  function showError(msg) {
    const el = $("drop-error");
    el.textContent = msg;
    el.hidden = false;
  }

  async function api(path, opts) {
    opts = opts || {};
    const headers = Object.assign({}, opts.headers || {});
    if (player && player.token) headers["X-Player-Token"] = player.token;
    if (opts.json !== undefined) {
      headers["Content-Type"] = "application/json";
      opts.body = JSON.stringify(opts.json);
    }
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), opts.timeout || 8000);
    try {
      return await fetch("/api" + path, {
        method: opts.method || "GET", headers, body: opts.body,
        keepalive: !!opts.keepalive, signal: ctrl.signal, cache: "no-store",
      });
    } finally {
      clearTimeout(timer);
    }
  }

  function setOffline() {
    online = false;
    $("offline-banner").hidden = false;
    $("player-card").hidden = true;
    $("leaderboard").hidden = true;
  }

  const fmtTime = (s) => {
    s = Number(s) || 0;
    const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60);
    return h ? h + "h " + m + "m" : m + "m";
  };

  // ---------- boot: language + API availability ----------
  async function boot() {
    let cfg = null;
    try {
      const r = await api("/config", { timeout: 4000 });
      const ct = r.headers.get("content-type") || "";
      if (r.ok && ct.indexOf("application/json") !== -1) cfg = await r.json();
    } catch (e) { /* unreachable */ }

    const saved = load(LS_LANG);
    const guess = (navigator.language || "").toLowerCase().indexOf("he") === 0 ? "he" : "en";
    applyLang(saved || (cfg && cfg.lang) || guess);

    if (!cfg) return setOffline();

    const raw = load(LS_PLAYER);
    if (raw) {
      try { player = JSON.parse(raw); } catch (e) { player = null; }
    }
    if (player) {
      const r = await api("/me").catch(() => null);
      if (r && r.status === 401) { player = null; store(LS_PLAYER, null); }
    }
    renderPlayer();
    refreshBoard();
    setInterval(refreshBoard, 60 * 1000);
  }

  function renderPlayer() {
    $("player-card").hidden = !online;
    $("register-form").hidden = !!player;
    $("player-info").hidden = !player;
    if (player) $("player-name").textContent = player.nickname;
  }

  $("register-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const nickname = $("nickname").value.trim();
    const r = await api("/players", { method: "POST", json: { nickname } }).catch(() => null);
    if (!r) return setOffline();
    if (!r.ok) return toast(t("nickBad"), "err");
    player = await r.json();
    store(LS_PLAYER, JSON.stringify(player));
    renderPlayer();
  });

  $("lang-toggle").addEventListener("click", () => {
    const next = lang === "he" ? "en" : "he";
    store(LS_LANG, next);
    applyLang(next);
  });

  // ---------- leaderboard (served from the read replica) ----------
  async function refreshBoard() {
    if (!online) return;
    const r = await api("/leaderboard").catch(() => null);
    if (r && r.ok) renderBoard(await r.json());
  }

  // One leaderboard row: name, optional system chip, stats. Every piece is its own <bdi>:
  // mixed Hebrew/English/numbers in one string get reordered by the browser in RTL
  // ("1h 16m · 5 שחקנים" showed up as "5 · 1h 16m שחקנים").
  function row(name, system, stats) {
    const el = document.createElement("li");
    const who = document.createElement("span");
    who.className = "who";
    const n = document.createElement("bdi");
    n.className = "name";
    n.textContent = name;
    n.title = name;
    who.append(n);
    if (SYSTEMS[system]) {
      const s = document.createElement("span");
      s.className = "sys";
      s.textContent = SYSTEMS[system].label;
      who.append(s);
    }
    const st = document.createElement("span");
    st.className = "stats";
    stats.forEach((x, i) => {
      if (i) {
        const d = document.createElement("span");
        d.className = "dot";
        d.setAttribute("aria-hidden", "true");
        d.textContent = "·";
        st.append(d);
      }
      const b = document.createElement("bdi");
      b.textContent = x;
      st.append(b);
    });
    el.append(who, st);
    return el;
  }

  const count = (n, one, many) => n + " " + t(Number(n) === 1 ? one : many); // "1 session", "2 sessions"

  function renderBoard(data) {
    lastBoard = data;
    if (!data) return;
    $("top-players").replaceChildren(...data.players.map((p) =>
      row(p.nickname, null, [fmtTime(p.seconds), count(p.sessions, "session", "sessions")])));
    $("top-games").replaceChildren(...data.games.map((g) =>
      row(g.title, g.platform, [fmtTime(g.seconds), count(g.players, "player", "players")])));
    $("board-empty").hidden = data.players.length + data.games.length > 0;
  }

  // ---------- ROM handling ----------
  let started = false;

  const extOf = (n) => { const i = n.lastIndexOf("."); return i === -1 ? "" : n.slice(i).toLowerCase(); };
  const cleanName = (n) => n.replace(/\.[^.]+$/, "").replace(/[_\-]+/g, " ").trim().slice(0, 80);

  async function sha256Hex(buf) {
    const d = await crypto.subtle.digest("SHA-256", buf);
    return Array.from(new Uint8Array(d)).map((b) => b.toString(16).padStart(2, "0")).join("");
  }

  // The system comes from the extension (first match in SYSTEMS order); archives (.zip/.7z)
  // need the user's choice.
  function systemFor(file) {
    const ext = extOf(file.name);
    const picked = $("system-select").value;
    if (ARCHIVES.indexOf(ext) !== -1) return picked !== "auto" ? { sys: picked } : { err: "needSystem" };
    // an explicit choice wins when the extension fits it (.pbp = PS1 or PSP)
    if (picked !== "auto" && SYSTEMS[picked].exts.indexOf(ext) !== -1) return { sys: picked };
    const found = Object.keys(SYSTEMS).find((k) => SYSTEMS[k].exts.indexOf(ext) !== -1);
    if (!found) return { err: "badType" };
    return { sys: found };
  }

  // Game id = SHA-256. Hashing a 1 GB disc image in the browser is slow and needs that much RAM,
  // so files over 64 MB get a fingerprint: SHA-256 of (size + first 8 MB + last 8 MB).
  async function romId(file) {
    if (file.size <= FULL_HASH_MAX) return sha256Hex(await file.arrayBuffer());
    const head = new Uint8Array(await file.slice(0, 8 * MB).arrayBuffer());
    const tail = new Uint8Array(await file.slice(file.size - 8 * MB).arrayBuffer());
    const size = new TextEncoder().encode("fp1:" + file.size + ":");
    const all = new Uint8Array(size.length + head.length + tail.length);
    all.set(size, 0); all.set(head, size.length); all.set(tail, size.length + head.length);
    return sha256Hex(all);
  }

  async function onFile(file) {
    if (started || !file) return;
    $("drop-error").hidden = true;
    const r = systemFor(file);
    if (r.err) return showError(t(r.err));
    const system = r.sys;
    if (file.size > SYSTEMS[system].maxMB * MB) return showError(t("tooBig"));
    if (SYSTEMS[system].threads && !window.crossOriginIsolated) return showError(t("pspNoThreads"));
    started = true;

    const title = cleanName(file.name);
    $("now-playing").textContent = t("hashing");
    const hash = await romId(file);

    // Offer to resume from a cloud save (save file lives on EFS)
    if (online && player) {
      const r = await api("/saves/" + hash + "/meta").catch(() => null);
      if (r && r.ok) {
        const meta = await r.json();
        $("drop-zone").hidden = true;
        $("resume-choice").hidden = false;
        $("resume-when").textContent = t("savedAt") + new Date(meta.updatedAt).toLocaleString(lang === "he" ? "he-IL" : "en-US");
        const choice = await new Promise((resolve) => {
          $("resume-yes").onclick = () => resolve(true);
          $("resume-no").onclick = () => resolve(false);
        });
        $("resume-choice").hidden = true;
        let stateUrl = null;
        if (choice) {
          const s = await api("/saves/" + hash, { timeout: 120000 }).catch(() => null);
          if (s && s.ok) stateUrl = URL.createObjectURL(await gunzipSave(await s.blob()));
        }
        return startEmulator(file, title, hash, system, stateUrl);
      }
    }
    startEmulator(file, title, hash, system, null);
  }

  function toBytes(x) {
    if (!x) return null;
    if (x instanceof Uint8Array) return x;
    if (x instanceof ArrayBuffer) return new Uint8Array(x);
    if (ArrayBuffer.isView(x)) return new Uint8Array(x.buffer, x.byteOffset, x.byteLength);
    return null;
  }

  // EmulatorJS keeps each game's settings menu in localStorage ("ejs-<id>-<system>-<name>-settings")
  // and those win over coreOptions. PSP settings saved with the old core (frameskip etc.) would
  // slow the new one down, so they are deleted once per browser.
  const LS_PSP_RESET = "retro.pspSettingsReset";
  const PSP_RESET_ID = "2026-12-13"; // = the PSP build date in EJS_PSP
  function dropOldPspSettings() {
    try {
      if (localStorage.getItem(LS_PSP_RESET) === PSP_RESET_ID) return;
      for (let i = localStorage.length - 1; i >= 0; i--) {
        const k = localStorage.key(i);
        if (/^ejs-\d+-psp-.*-settings$/.test(k)) localStorage.removeItem(k);
      }
      localStorage.setItem(LS_PSP_RESET, PSP_RESET_ID);
    } catch (e) { /* storage blocked: nothing saved, nothing to clean */ }
  }

  // The threaded PSP core dies when EmulatorJS calls the core's restart(): Emscripten throws
  // ExitStatus and the tab freezes (tested 2026-12-16). EmulatorJS calls it from
  //  - its page-unload handler: "Change game" reloads the page, and so do browser reload / close,
  //  - its Restart and Exit buttons.
  // So for threaded cores: hide those two buttons, and on unload run before EmulatorJS (this
  // listener is added before EmulatorJS loads): write the in-game save files (safe while
  // running, ~0.4 ms) and mark the game as stopped, so EmulatorJS skips its exit routine.
  function guardThreadedCore() {
    window.EJS_Buttons = { restart: false, exitEmulation: false };
    window.addEventListener("beforeunload", () => {
      const e = window.EJS_emulator;
      if (!e || !e.started) return;
      try { e.gameManager.saveSaveFiles(); } catch (x) { /* nothing to write */ }
      e.started = false;
    });
  }

  function startEmulator(file, title, hash, system, stateUrl) {
    const dataPath = SYSTEMS[system].data || EJS_CDN;
    currentTitle = "[" + SYSTEMS[system].label + "] " + title;
    window.EJS_player = "#game";
    window.EJS_core = system;
    if (system === "psp") dropOldPspSettings();
    if (SYSTEMS[system].threads) {
      window.EJS_threads = true; // PSP (ppsspp): needs SharedArrayBuffer
      guardThreadedCore();
    }
    if (SYSTEMS[system].coreOptions) window.EJS_defaultOptions = SYSTEMS[system].coreOptions;
    // Local testing only: http://localhost:8080/?ejsdebug=1 makes EmulatorJS log the core's
    // option keys ("Available core options" in the browser console). Never on the real site.
    // CDN builds only: debug mode loads the unminified sources, the PSP copy has none.
    if (location.hostname === "localhost" && !SYSTEMS[system].data &&
        new URLSearchParams(location.search).has("ejsdebug")) {
      window.EJS_DEBUG_XX = true;
    }
    window.EJS_gameUrl = URL.createObjectURL(file);
    window.EJS_gameName = title;
    window.EJS_gameID = parseInt(hash.slice(0, 7), 16); // stable per ROM, keeps local caches apart
    window.EJS_pathtodata = dataPath;
    window.EJS_startOnLoaded = true;
    window.EJS_color = "#ffcc33";
    window.EJS_backgroundColor = "#111111";
    // EmulatorJS has no Hebrew pack (he-HE.json is a 404 on its CDN): its menus stay in English.
    window.EJS_language = "en-US";
    if (stateUrl) window.EJS_loadStateURL = stateUrl;

    if (online && player) {
      window.EJS_onGameStart = () => trackPlay(hash, title, system);
      // Docs describe the argument as [screenshot, state]; some builds pass {screenshot, state}
      window.EJS_onSaveState = (d) => {
        const state = toBytes(Array.isArray(d) ? d[1] : d && d.state);
        if (state) uploadSave(hash, state);
      };
    }

    $("drop-zone").hidden = true;
    $("player-shell").hidden = false;
    document.body.classList.add("playing"); // stops the background animation (style.css)
    $("now-playing").textContent = t("nowPlaying") + currentTitle;
    $("now-playing").classList.add("on");
    $("eject").hidden = false;

    const s = document.createElement("script");
    s.src = dataPath + "loader.js";
    s.onerror = () => {
      $("now-playing").textContent = t("loadFail");
      $("now-playing").classList.remove("on");
    };
    document.body.appendChild(s);
  }

  // ---------- play tracking ----------
  let playId = null;
  let playStart = 0;

  async function trackPlay(hash, title, system) {
    const r = await api("/plays", { method: "POST", json: { romHash: hash, title, system } }).catch(() => null);
    if (!r || !r.ok) return;
    playId = (await r.json()).playId;
    playStart = Date.now();
    setInterval(() => heartbeat(false), HEARTBEAT_MS);
  }

  function heartbeat(final) {
    if (!playId) return;
    const seconds = Math.floor((Date.now() - playStart) / 1000);
    api("/plays/" + playId + "/heartbeat", { method: "POST", json: { seconds }, keepalive: final }).catch(() => {});
  }

  document.addEventListener("visibilitychange", () => { if (document.visibilityState === "hidden") heartbeat(true); });
  window.addEventListener("pagehide", () => heartbeat(true));

  // Cloud saves are gzipped in the browser: a PSP state is 40 MB raw (over the 32 MB limit)
  // and about 8 MB gzipped, and N64 / PS1 states shrink too (faster upload, less EFS).
  // Saves made before this change are raw: only data that starts with the gzip magic bytes
  // (1f 8b 08) is unpacked, and if unpacking fails the data is used as it is.
  async function gzipBytes(bytes) {
    const gz = new Blob([bytes]).stream().pipeThrough(new CompressionStream("gzip"));
    return new Uint8Array(await new Response(gz).arrayBuffer());
  }

  async function gunzipSave(blob) {
    const m = new Uint8Array(await blob.slice(0, 3).arrayBuffer());
    if (m[0] !== 0x1f || m[1] !== 0x8b || m[2] !== 0x08) return blob;
    try {
      return await new Response(blob.stream().pipeThrough(new DecompressionStream("gzip"))).blob();
    } catch (e) {
      return blob;
    }
  }

  async function uploadSave(hash, bytes) {
    const body = await gzipBytes(bytes).catch(() => bytes); // old browser: send it raw
    if (body.byteLength > MAX_SAVE_BYTES) return toast(t("saveTooBig"), "err");
    const r = await api("/saves/" + hash, {
      method: "PUT", body, timeout: 120000,
      headers: { "Content-Type": "application/octet-stream" },
    }).catch(() => null);
    const ok = !!(r && r.ok);
    toast(ok ? t("saved") : t("saveFail"), ok ? "ok" : "err");
  }

  // ---------- system picker + the chips under the title (both built from SYSTEMS, so the
  // list lives in one place) ----------
  (function buildSystemPicker() {
    const sel = $("system-select");
    const chips = $("systems");
    Object.keys(SYSTEMS).forEach((k) => {
      const o = document.createElement("option");
      o.value = k;
      o.textContent = SYSTEMS[k].label + (SYSTEMS[k].note ? " - " + SYSTEMS[k].note : "") +
        "  (" + SYSTEMS[k].exts.join(" ") + ")";
      sel.appendChild(o);
      const c = document.createElement("li");
      c.textContent = SYSTEMS[k].label;
      if (SYSTEMS[k].note) {
        const b = document.createElement("small");
        b.textContent = "BETA";
        b.title = SYSTEMS[k].note;
        c.append(b);
      }
      chips.appendChild(c);
    });
    const exts = [].concat(...Object.values(SYSTEMS).map((x) => x.exts), ARCHIVES);
    $("rom-input").setAttribute("accept", exts.join(","));
  })();

  // ---------- UI wiring ----------
  const dropZone = $("drop-zone");
  $("rom-input").addEventListener("change", (e) => onFile(e.target.files && e.target.files[0]));
  ["dragenter", "dragover"].forEach((ev) => dropZone.addEventListener(ev, (e) => { e.preventDefault(); dropZone.classList.add("dragover"); }));
  ["dragleave", "drop"].forEach((ev) => dropZone.addEventListener(ev, (e) => { e.preventDefault(); dropZone.classList.remove("dragover"); }));
  dropZone.addEventListener("drop", (e) => onFile(e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files[0]));

  // EmulatorJS has no clean teardown, so "eject" reloads the page
  $("eject").addEventListener("click", () => { heartbeat(true); location.reload(); });

  boot();
})();
