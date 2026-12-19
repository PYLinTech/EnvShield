(() => {
  "use strict";

  const MOD_ID = "envshield";
  const REPO_URL = "https://gitee.com/PYLinTech/EnvShield";
  const RULE_MAX_BYTES = 32768;
  const DRAFT_IDS = ["inp-teesim-pkg", "inp-boot-hash", "inp-uname-rel", "inp-uname-ver"];

  const RULE_ITEMS = [
    { id: "hma_blacklist",  title: "HMA 自定义黑名单",   sub: "hma_blacklist.txt",       effect: "即时生效",   hint: "每行一个包名，追加至内置黑名单，保存后自动同步。" },
    { id: "teesim_config",  title: "TEESimulator 配置",  sub: "teesim/config.json",      effect: "需重载服务", hint: "JSON 格式，保存后点击「重载服务」生效。" },
    { id: "nohello_umount", title: "NoHello 卸载规则",   sub: "nohello/umount",          effect: "新进程生效", hint: "每行一条挂载路径，保存后对新启动进程生效。" },
    { id: "sus_path",       title: "SUSFS 隐藏路径",     sub: "susfs/sus_path.txt",      effect: "重启生效",   hint: "每行一条路径，重启设备后生效。" },
    { id: "sus_mount",      title: "SUSFS 隐藏挂载",     sub: "susfs/sus_mount.txt",     effect: "重启生效",   hint: "每行一条挂载路径，重启设备后生效。" },
    { id: "try_umount",     title: "SUSFS 尝试卸载",     sub: "susfs/try_umount.txt",    effect: "重启生效",   hint: "每行一条挂载路径，重启设备后生效。" },
    { id: "sus_path_loop",  title: "SUSFS 延迟隐藏路径", sub: "susfs/sus_path_loop.txt", effect: "重启生效",   hint: "适用于开机较晚出现的路径，每行一条，重启生效。" }
  ];

  const PRESET_LIST = [
    { id: "full",    name: "完整模式",   badge: "推荐", desc: "启用全部隐藏与 Vector 框架" },
    { id: "stealth", name: "无框架模式", badge: "",     desc: "停用 Vector 及相关策略，保留其余隐藏" },
    { id: "minimal", name: "仅底层模式", badge: "",     desc: "停用 Zygisk，仅留内核、属性与密钥证明" }
  ];

  const PRESET_LABELS = {
    full:    "完整模式",
    stealth: "无框架模式",
    minimal: "仅底层模式",
    custom:  "自定义模式"
  };

  const CREDITS = [
    { name: "EnvShield",         ver: "",             author: "EnvShield",           role: "模块架构、属性修正、CLI 与 WebUI", license: "MIT" },
    { name: "ReZygisk",          ver: "d856648",      author: "PerformanC",          role: "Zygisk 运行时",                    license: "AGPL-3.0" },
    { name: "susfs4ksu-module",  ver: "v1.5.2+_R28",  author: "sidex15 / simonpunk", role: "SUSFS 内核态隐藏工具",             license: "AGPL-3.0" },
    { name: "NoHello",           ver: "v0.0.7",       author: "MhmRdd",              role: "进程级挂载隔离",                   license: "MIT" },
    { name: "TEESimulator",      ver: "v4.0",         author: "JingMatrix",          role: "keystore2 密钥证明代理",           license: "GPL-3.0" },
    { name: "PlayIntegrityFork", ver: "v19",          author: "osm0sis",             role: "Play Integrity 设备指纹适配",      license: "GPL-3.0" },
    { name: "ShadowHook",        ver: "Embedded",     author: "ByteDance",           role: "Native Hook 基础库",               license: "MIT" },
    { name: "HMA-OSS",           ver: "oss-179",      author: "frknkrc44",           role: "应用列表隔离",                     license: "AGPL-3.0" },
    { name: "Vector",            ver: "v2.2",         author: "JingMatrix",          role: "Zygisk 模块框架与管理器",          license: "GPL-3.0" }
  ];

  const ICONS = {
    shieldOk: `<svg viewBox="0 0 24 24" width="22" height="22" fill="currentColor" aria-hidden="true"><path d="M12 2 4 5v6.09c0 5.05 3.41 9.76 8 10.91 4.59-1.15 8-5.86 8-10.91V5l-8-3zm-1.06 13.54L7.4 12l1.41-1.41 2.12 2.12 4.24-4.24 1.41 1.41-5.64 5.66z"/></svg>`,
    shieldWarn: `<svg viewBox="0 0 24 24" width="22" height="22" fill="currentColor" aria-hidden="true"><path d="M12 2 4 5v6.09c0 5.05 3.41 9.76 8 10.91 4.59-1.15 8-5.86 8-10.91V5l-8-3zm1 14h-2v-2h2v2zm0-4h-2V7h2v5z"/></svg>`,
    layers: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="m11.99 18.54-7.37-5.73L3 14.07l9 7 9-7-1.63-1.27-7.38 5.74zM12 16l7.36-5.73L21 9l-9-7-9 7 1.63 1.27L12 16z"/></svg>`,
    kernel: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M15 9H9v6h6V9zm-2 4h-2v-2h2v2zm8-2V9h-2V7c0-1.1-.9-2-2-2h-2V3h-2v2h-2V3H9v2H7c-1.1 0-2 .9-2 2v2H3v2h2v2H3v2h2v2c0 1.1.9 2 2 2h2v2h2v-2h2v2h2v-2h2c1.1 0 2-.9 2-2v-2h2v-2h-2v-2h2zm-4 6H7V7h10v10z"/></svg>`,
    mount: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M12 7c2.76 0 5 2.24 5 5 0 .65-.13 1.26-.36 1.83l2.92 2.92c1.51-1.26 2.7-2.89 3.43-4.75-1.73-4.39-6-7.5-11-7.5-1.4 0-2.74.25-3.98.7l2.16 2.16C10.74 7.13 11.35 7 12 7zM2 4.27l2.28 2.28.46.46A11.804 11.804 0 0 0 1 12c1.73 4.39 6 7.5 11 7.5 1.55 0 3.03-.3 4.38-.84l.42.42L19.73 22 21 20.73 3.27 3 2 4.27zM7.53 9.8l1.55 1.55c-.05.21-.08.43-.08.65 0 1.66 1.34 3 3 3 .22 0 .44-.03.65-.08l1.55 1.55c-.67.33-1.41.53-2.2.53-2.76 0-5-2.24-5-5 0-.79.2-1.53.53-2.2zm4.31-.78 3.15 3.15.02-.16c0-1.66-1.34-3-3-3l-.17.01z"/></svg>`,
    tune: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M3 17v2h6v-2H3zM3 5v2h10V5H3zm10 16v-2h8v-2h-8v-2h-2v6h2zM7 9v2H3v2h4v2h2V9H7zm14 4v-2H11v2h10zm-6-4h2V7h4V5h-4V3h-2v6z"/></svg>`,
    usb: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M15 7v4h1v2h-3V5h2l-3-4-3 4h2v8H8v-2.07c.7-.37 1.2-1.08 1.2-1.93 0-1.21-.99-2.2-2.2-2.2-1.21 0-2.2.99-2.2 2.2 0 .85.5 1.56 1.2 1.93V13c0 1.11.89 2 2 2h3v3.05c-.71.37-1.2 1.1-1.2 1.95 0 1.22.99 2.2 2.2 2.2s2.2-.98 2.2-2.2c0-.85-.49-1.58-1.2-1.95V15h3c1.11 0 2-.89 2-2v-2h1V7h-4z"/></svg>`,
    key: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M12.65 10A5.99 5.99 0 0 0 7 6c-3.31 0-6 2.69-6 6s2.69 6 6 6a5.99 5.99 0 0 0 5.65-4H17v4h4v-4h2v-4H12.65zM7 14c-1.1 0-2-.9-2-2s.9-2 2-2 2 .9 2 2-.9 2-2 2z"/></svg>`,
    verified: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="m23 12-2.44-2.79.34-3.69-3.61-.82-1.89-3.2L12 2.96 8.6 1.5 6.71 4.69 3.1 5.5l.34 3.7L1 12l2.44 2.79-.34 3.7 3.61.82L8.6 22.5l3.4-1.47 3.4 1.46 1.89-3.19 3.61-.82-.34-3.69L23 12zm-12.91 4.72-3.8-3.81 1.48-1.48 2.32 2.33 5.85-5.87 1.48 1.48-7.33 7.35z"/></svg>`,
    apps: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M4 8h4V4H4v4zm6 12h4v-4h-4v4zm-6 0h4v-4H4v4zm0-6h4v-4H4v4zm6 0h4v-4h-4v4zm6-10v4h4V4h-4zm-6 4h4V4h-4v4zm6 6h4v-4h-4v4zm0 6h4v-4h-4v4z"/></svg>`,
    extension: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M20.5 11H19V7c0-1.1-.9-2-2-2h-4V3.5a2.5 2.5 0 0 0-5 0V5H4c-1.1 0-1.99.9-1.99 2v3.8H3.5c1.49 0 2.7 1.21 2.7 2.7s-1.21 2.7-2.7 2.7H2V20c0 1.1.9 2 2 2h3.8v-1.5c0-1.49 1.21-2.7 2.7-2.7s2.7 1.21 2.7 2.7V22H17c1.1 0 2-.9 2-2v-4h1.5a2.5 2.5 0 0 0 0-5z"/></svg>`,
    reload: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M17.65 6.35A7.958 7.958 0 0 0 12 4c-4.42 0-7.99 3.58-7.99 8s3.57 8 7.99 8c3.73 0 6.84-2.55 7.73-6h-2.08A5.99 5.99 0 0 1 12 18c-3.31 0-6-2.69-6-6s2.69-6 6-6c1.66 0 3.14.69 4.22 1.78L13 11h7V4l-2.35 2.35z"/></svg>`,
    file: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M14 2H6c-1.1 0-1.99.9-1.99 2L4 20c0 1.1.89 2 1.99 2H18c1.1 0 2-.9 2-2V8l-6-6zm2 16H8v-2h8v2zm0-4H8v-2h8v2zm-3-5V3.5L18.5 9H13z"/></svg>`,
    warn: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M1 21h22L12 2 1 21zm12-3h-2v-2h2v2zm0-4h-2v-4h2v4z"/></svg>`,
    heart: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M12 21.35l-1.45-1.32C5.4 15.36 2 12.28 2 8.5 2 5.42 4.42 3 7.5 3c1.74 0 3.41.81 4.5 2.09C13.09 3.81 14.76 3 16.5 3 19.58 3 22 5.42 22 8.5c0 3.78-3.4 6.86-8.55 11.54L12 21.35z"/></svg>`,
    repo: `<svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor" aria-hidden="true"><path d="M9.4 16.6 4.8 12l4.6-4.6L8 6l-6 6 6 6 1.4-1.4zm5.2 0 4.6-4.6-4.6-4.6L16 6l6 6-6 6-1.4-1.4z"/></svg>`,
    external: `<svg viewBox="0 0 24 24" width="17" height="17" fill="currentColor" aria-hidden="true"><path d="M19 19H5V5h7V3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14c1.1 0 2-.9 2-2v-7h-2v7zM14 3v2h3.59l-9.83 9.83 1.41 1.41L19 6.41V10h2V3h-7z"/></svg>`,
    chevron: `<svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor" aria-hidden="true"><path d="M10 6 8.59 7.41 13.17 12l-4.58 4.59L10 18l6-6z"/></svg>`,
    close: `<svg viewBox="0 0 24 24" width="15" height="15" fill="currentColor" aria-hidden="true"><path d="M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z"/></svg>`,
    down: `<svg class="fold-arrow" viewBox="0 0 24 24" width="20" height="20" fill="currentColor" aria-hidden="true"><path d="M7.41 8.59 12 13.17l4.59-4.58L18 10l-6 6-6-6 1.41-1.41z"/></svg>`
  };

  let cbSeq = 0;
  let reqSeq = 0;
  let appliedSeq = 0;
  let busy = 0;
  let snackTimer = 0;
  let rebootTimer = 0;
  let lkmConfirmTimer = 0;
  let rebootNoticeTimer = 0;
  let prevRebootPending = false;
  let modDirCache = null;
  let inflightLoad = null;

  let currentTab = "overview";
  let state = null;
  let stateGen = 0;
  const renderedGen = { overview: 0, protect: 0, advanced: 0 };
  const foldState = {};

  let activeDetail = "";
  let pifStrong = false;
  let pifMatch = false;
  let logTag = "ALL";
  let rawLogs = "";
  let activeRuleId = "";
  let ruleSavedText = "";
  let ruleCloseArmed = false;
  const triggerStack = [];

  // Floating self-drawn overlay scrollbar (tracks active vertical scroller strictly inside its bounds)
  let vsEl = null;
  let vsHideTimer = 0;
  let vsRaf = 0;
  let vsDrag = null;

  function hideVScroll() {
    clearTimeout(vsHideTimer);
    document.getElementById("vscroll")?.classList.remove("is-visible", "is-dragging");
  }

  function syncVScroll(el) {
    const bar = document.getElementById("vscroll");
    const thumb = document.getElementById("vscroll-thumb");
    if (!bar || !thumb || !el || !document.contains(el)) return hideVScroll();
    const maxScroll = el.scrollHeight - el.clientHeight;
    if (maxScroll <= 2) return hideVScroll();
    const r = el.getBoundingClientRect();
    if (r.height <= 40 || r.width <= 0) return hideVScroll();
    const pad = el.id === "main-scroll" ? 6 : 10;
    const trackH = Math.max(0, r.height - pad * 2);
    if (trackH <= 20) return hideVScroll();
    const thumbH = Math.max(28, Math.min(trackH, Math.round(trackH * (el.clientHeight / el.scrollHeight))));
    const progress = Math.min(1, Math.max(0, el.scrollTop / maxScroll));
    const thumbY = Math.round((trackH - thumbH) * progress);

    bar.style.top = `${Math.round(r.top + pad)}px`;
    bar.style.right = `${Math.max(0, Math.round(window.innerWidth - r.right))}px`;
    bar.style.height = `${Math.round(trackH)}px`;
    bar.style.zIndex = el.closest(".sheet-backdrop") ? "48" : "22";
    thumb.style.height = `${thumbH}px`;
    thumb.style.transform = `translateY(${thumbY}px)`;
    bar.classList.add("is-visible");
    clearTimeout(vsHideTimer);
    if (!vsDrag) vsHideTimer = setTimeout(() => bar.classList.remove("is-visible"), 850);
  }

  function scheduleVScroll(el) {
    vsEl = el;
    if (vsRaf) return;
    vsRaf = requestAnimationFrame(() => {
      vsRaf = 0;
      if (vsEl) syncVScroll(vsEl);
    });
  }

  function hasKsu() {
    return typeof window !== "undefined" && typeof window.ksu?.exec === "function";
  }

  function getModDir() {
    if (modDirCache) return modDirCache;
    try {
      if (typeof window.ksu?.moduleInfo === "function") {
        const raw = window.ksu.moduleInfo();
        const info = typeof raw === "string" ? JSON.parse(raw) : raw;
        if (info?.moduleDir) return (modDirCache = info.moduleDir);
        if (info?.id) return (modDirCache = `/data/adb/modules/${info.id}`);
      }
    } catch (_) {}
    return (modDirCache = `/data/adb/modules/${MOD_ID}`);
  }

  function shQuote(str) {
    return `'${String(str).replace(/'/g, `'\\''`)}'`;
  }

  function toBase64Utf8(str) {
    const bytes = new TextEncoder().encode(str);
    let bin = "";
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin);
  }

  function ksuExec(cmd, options = {}, timeoutMs = 30000) {
    return new Promise((resolve, reject) => {
      const cb = `__es_cb_${Date.now()}_${cbSeq++}`;
      let timer = 0;
      const done = () => {
        if (timer) clearTimeout(timer);
        delete window[cb];
      };
      window[cb] = (errno, stdout, stderr) => {
        done();
        resolve({ errno: Number(errno), stdout: String(stdout ?? ""), stderr: String(stderr ?? "") });
      };
      timer = setTimeout(() => {
        done();
        reject(new Error("响应超时，请稍后重试"));
      }, timeoutMs);
      try {
        window.ksu.exec(cmd, JSON.stringify(options), cb);
      } catch (err) {
        done();
        reject(err);
      }
    });
  }

  function setBusy(delta) {
    busy = Math.max(0, busy + delta);
    document.getElementById("progress-bar")?.classList.toggle("is-active", busy > 0);
    document.getElementById("btn-refresh")?.classList.toggle("is-spinning", busy > 0);
  }

  function parseLastJson(stdout) {
    const lines = String(stdout || "").trim().split("\n");
    for (let i = lines.length - 1; i >= 0; i--) {
      const line = lines[i].trim();
      if (line.startsWith("{")) return JSON.parse(line);
    }
    return null;
  }

  async function envctl(args, timeoutMs = 30000) {
    if (!hasKsu()) throw new Error("未检测到 KernelSU 环境");
    const dir = getModDir();
    const bin = shQuote(`${dir}/bin/envctl`);
    const argv = args.map(shQuote).join(" ");
    const cmd = `if [ -x /data/adb/ksu/bin/busybox ]; then exec /data/adb/ksu/bin/busybox sh ${bin} -j ${argv}; else exec sh ${bin} -j ${argv}; fi`;
    setBusy(1);
    try {
      const res = await ksuExec(cmd, { cwd: dir }, timeoutMs);
      const parsed = parseLastJson(res.stdout);
      if (!parsed) throw new Error(res.stderr.trim() || `返回数据异常 (${res.errno})`);
      if (parsed.ok === false) throw new Error(parsed.message || "操作未成功");
      return parsed;
    } finally {
      setBusy(-1);
    }
  }

  function notify(msg) {
    if (!msg) return;
    const text = String(msg).trim();
    if (!text) return;
    const el = document.getElementById("snackbar");
    if (!el) return;
    el.textContent = text;
    el.classList.add("is-visible");
    clearTimeout(snackTimer);
    snackTimer = setTimeout(() => el.classList.remove("is-visible"), 2600);
  }

  async function copyText(text, okMsg = "已复制") {
    try {
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(text);
        notify(okMsg);
        return;
      }
    } catch (_) {}
    const ta = document.createElement("textarea");
    ta.value = text;
    ta.style.position = "fixed";
    ta.style.opacity = "0";
    document.body.appendChild(ta);
    ta.select();
    try {
      document.execCommand("copy");
      notify(okMsg);
    } catch (_) {
      notify("复制失败");
    } finally {
      ta.remove();
    }
  }

  function esc(v) {
    return String(v ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function formatMod(name) {
    return String(name || "").replace(/^envshield\/plugins\//, "");
  }

  function formatZygiskAbi(v) {
    if (v === "64/32") return "64 / 32 位";
    if (v === "64") return "64 位";
    if (v === "32") return "32 位";
    if (v === "init") return "初始化中";
    return "未运行";
  }

  function isZygiskActive(v) {
    return v === "64/32" || v === "64" || v === "32";
  }

  function mergeState(prev, next) {
    if (!prev || !next || next.fast !== true) return next;
    return {
      preset: next.preset || prev.preset,
      module: prev.module,
      system: { ...prev.system, ...next.system },
      config: next.config,
      runtime: { ...prev.runtime, ...next.runtime },
      doctor: next.doctor
    };
  }

  function snapshotDrafts() {
    const activeId = document.activeElement?.id || "";
    const values = {};
    DRAFT_IDS.forEach((id) => {
      const el = document.getElementById(id);
      if (el && el.value) values[id] = el.value;
    });
    return { activeId, values };
  }

  function restoreDrafts(snap) {
    if (!snap) return;
    Object.entries(snap.values).forEach(([id, val]) => {
      const el = document.getElementById(id);
      if (el && !el.value) el.value = val;
    });
    if (snap.activeId && DRAFT_IDS.includes(snap.activeId)) {
      document.getElementById(snap.activeId)?.focus({ preventScroll: true });
    }
  }

  function showRebootNotice() {
    const el = document.getElementById("reboot-banner");
    if (!el) return;
    el.classList.add("is-visible");
    clearTimeout(rebootNoticeTimer);
    rebootNoticeTimer = setTimeout(() => el.classList.remove("is-visible"), 3000);
  }

  function applyState(next, seq = ++reqSeq) {
    if (seq < appliedSeq) return;
    appliedSeq = seq;
    state = mergeState(state, next);
    stateGen++;
    const verEl = document.getElementById("mod-version");
    const ver = state.module?.version || "";
    verEl.textContent = ver;
    verEl.hidden = !ver;
    const pending = Boolean(state.system?.reboot_pending);
    document.getElementById("top-reboot-badge").hidden = !pending;
    document.getElementById("btn-reboot").hidden = !pending;
    if (pending && !prevRebootPending) showRebootNotice();
    if (!pending) {
      clearTimeout(rebootNoticeTimer);
      document.getElementById("reboot-banner")?.classList.remove("is-visible");
    }
    prevRebootPending = pending;
    renderActiveTab();
    if (activeDetail && !document.getElementById("detail-sheet-backdrop")?.hidden) {
      renderDetailSheet(activeDetail);
    }
  }

  function switchBtn(key, checked, label, disabled = false) {
    return `<button type="button" class="switch" role="switch" aria-checked="${checked ? "true" : "false"}" aria-label="${esc(label)}" data-switch="${esc(key)}" ${disabled ? "disabled" : ""}></button>`;
  }

  function switchRow(key, title, sub, checked) {
    return `<div class="item"><div class="copy"><div class="title">${esc(title)}</div><div class="sub">${esc(sub)}</div></div>${switchBtn(key, checked, title)}</div>`;
  }

  function segGroup(attrName, target, current, opts, label) {
    return `<div class="seg" role="group" aria-label="${esc(label)}">${opts
      .map(([v, text]) => `<button type="button" class="${current === v ? "is-selected" : ""}" aria-pressed="${current === v ? "true" : "false"}" ${attrName}="${esc(target)}" data-seg-val="${esc(v)}">${text}</button>`)
      .join("")}</div>`;
  }

  function isFoldOpen(id, defaultOpen = false) {
    return id in foldState ? foldState[id] : defaultOpen;
  }

  function foldCard(id, { icon = "", iconCls = "", title, tag = "", sub = "", body, defaultOpen = false }) {
    const open = isFoldOpen(id, defaultOpen);
    return `<details class="fold" data-fold="${esc(id)}" ${open ? "open" : ""}>
      <summary class="fold-sum" aria-expanded="${open ? "true" : "false"}">
        <div class="item-main">
          ${icon ? `<span class="lead-icon ${iconCls}">${icon}</span>` : ""}
          <div class="copy">
            <div class="title">${esc(title)}${tag}</div>
            ${sub ? `<div class="sub">${esc(sub)}</div>` : ""}
          </div>
        </div>
        ${ICONS.down}
      </summary>
      <div class="fold-body">${body}</div>
    </details>`;
  }

  // ── Tab 1: Overview (Status + Shortcuts + Collapsible Environment Details) ──
  function renderOverview(d) {
    const { system, config, runtime, doctor, preset } = d;
    const conflicts = doctor.conflicts || [];
    const warnings = doctor.warnings || [];
    const zygiskOk = config.ENABLE_ZYGISK === "1" && isZygiskActive(runtime.zygisk_state);
    const abiText = formatZygiskAbi(runtime.zygisk_state);
    const mods = Array.isArray(runtime.zygisk_modules) ? runtime.zygisk_modules.map(formatMod) : [];
    const presetName = PRESET_LABELS[preset] || PRESET_LABELS.custom;

    const hero = document.getElementById("hero-card");
    const heroIcon = document.getElementById("hero-icon");
    const heroTitle = document.getElementById("hero-title");
    const heroSub = document.getElementById("hero-sub");
    hero.classList.remove("is-ok", "is-warn");

    if (warnings.length > 0) {
      hero.classList.add("is-warn");
      heroIcon.innerHTML = ICONS.shieldWarn;
      heroTitle.textContent = conflicts.length > 0 ? "检测到冲突模块" : `存在 ${warnings.length} 项异常`;
      heroSub.textContent = conflicts.length > 0
        ? `冲突模块：${conflicts.join("、")}`
        : warnings[0];
    } else if (zygiskOk || config.ENABLE_ZYGISK === "0") {
      hero.classList.add("is-ok");
      heroIcon.innerHTML = ICONS.shieldOk;
      heroTitle.textContent = "运行正常";
      heroSub.textContent = config.ENABLE_ZYGISK === "0"
        ? `${presetName} · 无 Zygisk 注入`
        : (runtime.hma_mode === "auto"
          ? `${presetName} · HMA 已覆盖 ${runtime.hma_scope_count || 0} 个应用`
          : `${presetName} · 已加载 ${mods.length} 个插件`);
    } else {
      hero.classList.add("is-warn");
      heroIcon.innerHTML = ICONS.shieldWarn;
      heroTitle.textContent = "等待重启生效";
      heroSub.textContent = "ReZygisk 尚未加载，请重启设备";
    }

    const pills = [
      { dot: config.ENABLE_ZYGISK === "0" ? "info" : (zygiskOk ? "ok" : "warn"), text: config.ENABLE_ZYGISK === "0" ? "Zygisk 已停用" : (zygiskOk ? `Zygisk ${abiText}` : "Zygisk 未加载") },
      runtime.susfs_active
        ? { dot: "ok", text: "SUSFS 生效" }
        : { dot: runtime.nohello_effective ? "ok" : "info", text: runtime.nohello_effective ? "NoHello 隔离" : "挂载隔离未启" },
      { dot: system.vb_state === "green" && system.vb_lock === "locked" ? "ok" : "info", text: system.vb_state === "green" && system.vb_lock === "locked" ? "启动属性已锁定" : "启动属性未修正" }
    ];
    document.getElementById("hero-pills").innerHTML = pills
      .map((p) => `<span class="status-pill"><span class="dot ${p.dot}"></span>${esc(p.text)}</span>`)
      .join("");

    // Attention queue (hidden when healthy)
    const tasks = [];
    if (conflicts.length > 0) {
      tasks.push(`<div class="item">
        <div class="item-main">
          <span class="lead-icon is-warn">${ICONS.warn}</span>
          <div class="copy">
            <div class="title">存在同类型模块冲突</div>
            <div class="sub">${esc(conflicts.join("、"))} 与内置组件同时启用</div>
          </div>
        </div>
        <button type="button" class="btn btn-tonal" data-action="disable-conflicts">自动避让</button>
      </div>`);
    }
    warnings.filter((w) => !w.includes("同时启用") && !w.includes("与内置 ReZygisk 冲突")).forEach((w) => {
      tasks.push(`<div class="item">
        <div class="item-main">
          <span class="lead-icon is-warn">${ICONS.warn}</span>
          <div class="copy">
            <div class="title">运行提示</div>
            <div class="sub">${esc(w)}</div>
          </div>
        </div>
      </div>`);
    });
    if (config.ENABLE_PIF === "1" && !runtime.pif_configured && config.AUTO_PIF_FETCH !== "1") {
      tasks.push(`<div class="item">
        <div class="item-main">
          <span class="lead-icon">${ICONS.verified}</span>
          <div class="copy">
            <div class="title">Play Integrity 指纹未配置</div>
            <div class="sub">拉取后可用于 Play 完整性校验</div>
          </div>
        </div>
        <button type="button" class="btn btn-tonal" data-action="pif-fetch">获取</button>
      </div>`);
    }
    if (config.ENABLE_HMA === "1" && config.AUTO_HMA_CONFIG !== "1" && !runtime.hma_running && Array.isArray(runtime.risky_apps) && runtime.risky_apps.length > 0) {
      tasks.push(`<button type="button" class="row-btn" data-open-detail="hma">
        <div class="item-main">
          <span class="lead-icon">${ICONS.apps}</span>
          <div class="copy">
            <div class="title">检测到 ${runtime.risky_apps.length} 个黑名单应用</div>
            <div class="sub">点击查看包名或切回自动维护</div>
          </div>
        </div>
        <span class="chevron">${ICONS.chevron}</span>
      </button>`);
    }
    const attWrap = document.getElementById("attention-wrap");
    attWrap.hidden = tasks.length === 0;
    if (tasks.length > 0) document.getElementById("attention-list").innerHTML = tasks.join("");

    // 2x2 Quick Actions
    const vecReady = config.ENABLE_ZYGISK === "1" && config.ENABLE_VECTOR === "1";
    const hmaEnabled = config.ENABLE_ZYGISK === "1" && config.ENABLE_HMA === "1";
    const teeReady = config.ENABLE_TEESIM === "1";
    const lkm = runtime.lkm_patch || {};
    const lkmActive = Boolean(lkm.supported && lkm.enabled && lkm.hook_active);
    const syncReady = hmaEnabled || lkmActive || (teeReady && config.AUTO_TEESIM_SCOPE === "1") || (vecReady && config.VECTOR_DEX2OAT_GUARD !== "0");
    let syncSub = "已停用";
    if (syncReady) {
      if (hmaEnabled && lkmActive) syncSub = `HMA ${runtime.hma_scope_count || 0} · 内核 ${lkm.hidden_count || 0} 项`;
      else if (lkmActive) syncSub = `内核隐藏 ${lkm.hidden_count || 0} 项`;
      else if (hmaEnabled) syncSub = runtime.hma_mode === "auto" ? `覆盖 ${runtime.hma_scope_count || 0} 个应用` : "刷新规则配置";
      else syncSub = "刷新关联规则";
    }
    const hmaTile = `<button type="button" class="quick-tile is-tonal" data-action="hma-sync" ${syncReady ? "" : "disabled"}>
        <span class="quick-icon">${ICONS.apps}</span>
        <span class="quick-copy"><div class="quick-title">同步规则</div><div class="quick-sub">${esc(syncSub)}</div></span>
      </button>`;

    document.getElementById("quick-actions").innerHTML = [
      `<button type="button" class="quick-tile" data-action="open-vector" ${vecReady ? "" : "disabled"}>
        <span class="quick-icon">${ICONS.extension}</span>
        <span class="quick-copy"><div class="quick-title">打开 Vector</div><div class="quick-sub">${vecReady ? "模块管理" : "已停用"}</div></span>
      </button>`,
      `<button type="button" class="quick-tile" data-action="pif-fetch" ${config.ENABLE_PIF === "1" ? "" : "disabled"}>
        <span class="quick-icon">${ICONS.verified}</span>
        <span class="quick-copy"><div class="quick-title">更新指纹</div><div class="quick-sub">${config.ENABLE_PIF !== "1" ? "已停用" : (runtime.pif_configured ? esc(runtime.pif_patch || "已配置") : "获取设备指纹")}</div></span>
      </button>`,
      hmaTile,
      `<button type="button" class="quick-tile is-tonal" data-action="restart-daemons" ${teeReady ? "" : "disabled"}>
        <span class="quick-icon">${ICONS.reload}</span>
        <span class="quick-copy"><div class="quick-title">重载服务</div><div class="quick-sub">${!teeReady ? "已停用" : (runtime.teesim_keybox ? "已加载 keybox" : "重载后台进程")}</div></span>
      </button>`
    ].join("");

    // Manual 3-mode ADB control (zero redundant subtitle)
    const adbMode = system.adb_mode || "off";
    const adbBadge = {
      off:  { tag: "已关闭",     cls: "ok" },
      usb:  { tag: "仅 USB",     cls: "warn" },
      wifi: { tag: "USB + 无线", cls: "warn" }
    }[adbMode] || { tag: "已关闭", cls: "ok" };

    document.getElementById("adb-control").innerHTML = `
      <div class="item item-col">
        <div class="item-head">
          <div class="item-main">
            <span class="lead-icon ${adbMode === "off" ? "is-ok" : "is-warn"}">${ICONS.usb}</span>
            <div class="title">USB 与无线调试</div>
          </div>
          <span class="tag ${adbBadge.cls}">${adbBadge.tag}</span>
        </div>
        <div class="seg" role="group" aria-label="ADB 调试模式">
          <button type="button" class="${adbMode === "off" ? "is-selected" : ""}" aria-pressed="${adbMode === "off"}" data-adb-mode="off">关闭</button>
          <button type="button" class="${adbMode === "usb" ? "is-selected" : ""}" aria-pressed="${adbMode === "usb"}" data-adb-mode="usb">仅 USB</button>
          <button type="button" class="${adbMode === "wifi" ? "is-selected" : ""}" aria-pressed="${adbMode === "wifi"}" data-adb-mode="wifi">USB + 无线</button>
        </div>
      </div>`;

    // Collapsible Runtime Environment Info (all read-only telemetry lives here)
    const daemons = [
      runtime.teesim_running ? "TEESim" : "",
      runtime.vector_running ? "Vector" : ""
    ].filter(Boolean).join(" / ") || "无运行中";
    document.getElementById("overview-env").innerHTML = foldCard("env-info", {
      icon: ICONS.kernel,
      title: "系统与进程",
      sub: `${system.selinux || "-"} · ${mods.length} 个插件 · ${daemons}`,
      body: `<div class="fold-pad">
        <div class="spec-grid">
          <div class="spec-cell">
            <div class="spec-label">ReZygisk</div>
            <div class="spec-val">${esc(abiText)}</div>
          </div>
          <div class="spec-cell">
            <div class="spec-label">SELinux</div>
            <div class="spec-val">${esc(system.selinux || "-")}</div>
          </div>
          <div class="spec-cell">
            <div class="spec-label">Verified Boot</div>
            <div class="spec-val mono">${esc(system.vb_state || "-")} / ${esc(system.vb_lock || "-")}</div>
          </div>
          <div class="spec-cell">
            <div class="spec-label">守护进程</div>
            <div class="spec-val">${esc(daemons)}</div>
          </div>
        </div>
        <div class="spec-line">
          <div class="copy">
            <div class="spec-label">已加载插件（${mods.length}）</div>
            <div class="spec-line-val mono">${esc(mods.length ? mods.join(" · ") : "无")}</div>
          </div>
        </div>
        <button type="button" class="spec-line-btn" data-copy="${esc(system.kernel)}">
          <div class="copy">
            <div class="spec-label">内核版本</div>
            <div class="spec-line-val mono">${esc(system.kernel)}</div>
          </div>
          <span class="spec-copy">复制</span>
        </button>
        <div class="btn-row">
          <button type="button" class="btn btn-tonal" id="btn-env-logs">查看运行日志</button>
        </div>
      </div>`
    });
  }

  // ── Tab 2: Protection (ALL Key Switches + Tap Left to Configure) ────────────
  function renderProtect(d) {
    const { config, runtime, preset } = d;
    const zOff = config.ENABLE_ZYGISK !== "1";
    const abiText = formatZygiskAbi(runtime.zygisk_state);
    const zygiskActive = isZygiskActive(runtime.zygisk_state);

    document.getElementById("preset-custom-tag").hidden = preset !== "custom";
    document.getElementById("protect-presets").innerHTML = PRESET_LIST.map((p) => {
      const sel = preset === p.id;
      return `<button type="button" class="radio-row ${sel ? "is-selected" : ""}" role="radio" aria-checked="${sel}" data-preset="${p.id}">
        <div class="copy">
          <div class="title">${p.name}${p.badge ? `<span class="tag ok">${p.badge}</span>` : ""}</div>
          <div class="sub">${p.desc}</div>
        </div>
        <span class="radio-dot" aria-hidden="true"></span>
      </button>`;
    }).join("");

    const isoSub = runtime.susfs_active
      ? `SUSFS (${runtime.susfs_version}) 生效中`
      : (runtime.nohello_effective
        ? "NoHello 进程挂载隔离中"
        : (zOff ? "ReZygisk 已停用，未运行" : "已停用"));

    document.getElementById("protect-base").innerHTML = [
      `<div class="item">
        <div class="item-main">
          <span class="lead-icon ${config.ENABLE_ZYGISK === "1" ? "is-active" : ""}">${ICONS.layers}</span>
          <div class="copy">
            <div class="title">ReZygisk <span class="tag ${zygiskActive ? "ok" : ""}">${esc(abiText)}</span></div>
            <div class="sub">Zygisk 运行时，关闭后下方注入功能停用</div>
          </div>
        </div>
        ${switchBtn("ENABLE_ZYGISK", config.ENABLE_ZYGISK === "1", "ReZygisk")}
      </div>`,
      `<div class="item">
        <div class="item-main">
          <span class="lead-icon ${config.ENABLE_PROPS === "1" ? "is-active" : ""}">${ICONS.tune}</span>
          <div class="copy">
            <div class="title">系统属性修正</div>
            <div class="sub">修正 Bootloader 与系统构建属性</div>
          </div>
        </div>
        ${switchBtn("ENABLE_PROPS", config.ENABLE_PROPS === "1", "系统属性修正")}
      </div>`,
      `<button type="button" class="row-btn" data-goto-tab="advanced" data-open-fold="adv-arbitration">
        <div class="item-main">
          <span class="lead-icon ${runtime.susfs_active || runtime.nohello_effective ? "is-ok" : ""}">${ICONS.mount}</span>
          <div class="copy">
            <div class="title">底层隐藏引擎</div>
            <div class="sub">${esc(isoSub)}</div>
          </div>
        </div>
        <span class="chevron">${ICONS.chevron}</span>
      </button>`
    ].join("");

    // Two-Target Master Switch Rows (Left -> Detail Sheet, Right -> Toggle Switch)
    const hmaOn = !zOff && config.ENABLE_HMA === "1";
    const hmaSub = zOff && config.ENABLE_HMA === "1"
      ? "需先启用 ReZygisk"
      : (!hmaOn ? "HMA-OSS · 已停用" : (runtime.hma_mode === "auto" ? `HMA-OSS · 自动覆盖 ${runtime.hma_scope_count || 0} 个` : "HMA-OSS · 手动规则"));

    const pifOn = !zOff && config.ENABLE_PIF === "1";
    const pifSub = zOff && config.ENABLE_PIF === "1"
      ? "需先启用 ReZygisk"
      : (!pifOn ? "已停用" : (runtime.pif_configured ? `${runtime.pif_model || "已配置"} · ${runtime.pif_patch || ""}` : "尚未获取设备指纹"));

    const teeOn = config.ENABLE_TEESIM === "1";
    const tsCount = Array.isArray(runtime.teesim_apps) ? runtime.teesim_apps.length : 0;
    const teeSub = !teeOn
      ? "TEESimulator · 已停用"
      : (runtime.teesim_keybox ? `TEESimulator · 已加载 keybox` : `TEESimulator · 默认兼容 (${tsCount})`);

    const vecOn = !zOff && config.ENABLE_VECTOR === "1";
    const vecSub = zOff && config.ENABLE_VECTOR === "1"
      ? "需先启用 ReZygisk"
      : (!vecOn ? "已停用" : (runtime.vector_running ? "运行中" : "未运行"));

    const splitRow = (id, key, icon, iconCls, title, sub, checked, dimmed = false) => `
      <div class="split-item ${dimmed ? "is-dimmed" : ""}">
        <button type="button" class="split-main" data-open-detail="${id}">
          <span class="lead-icon ${iconCls}">${icon}</span>
          <div class="copy">
            <div class="title">${esc(title)}</div>
            <div class="sub">${esc(sub)}</div>
          </div>
          <span class="chevron">${ICONS.chevron}</span>
        </button>
        <div class="split-end">
          <span class="split-sep" aria-hidden="true"></span>
          ${switchBtn(key, checked, title)}
        </div>
      </div>`;

    document.getElementById("protect-modules").innerHTML = [
      splitRow("hma", "ENABLE_HMA", ICONS.apps, hmaOn && runtime.hma_running ? "is-ok" : "", "应用列表隐藏", hmaSub, config.ENABLE_HMA === "1", zOff),
      splitRow("pif", "ENABLE_PIF", ICONS.verified, pifOn && runtime.pif_configured ? "is-ok" : (pifOn ? "is-warn" : ""), "Play Integrity", pifSub, config.ENABLE_PIF === "1", zOff),
      splitRow("tee", "ENABLE_TEESIM", ICONS.key, teeOn && runtime.teesim_keybox ? "is-ok" : (teeOn ? "is-active" : ""), "密钥证明", teeSub, config.ENABLE_TEESIM === "1", false),
      splitRow("vector", "ENABLE_VECTOR", ICONS.extension, vecOn && runtime.vector_running ? "is-ok" : "", "Vector 框架", vecSub, config.ENABLE_VECTOR === "1", zOff)
    ].join("");
  }

  // ── Tab 3: Advanced (Pure Enhanced Custom Settings, Collapsible) ────────────
  function renderAdvanced(d) {
    const { config, runtime } = d;
    const zOff = config.ENABLE_ZYGISK !== "1";

    // 1. Property enhancements + Collapsible VerifiedBootHash
    document.getElementById("adv-props").innerHTML = [
      switchRow("PROPS_DEL_VERITY_ERR", "清理校验报错与残留属性", "移除 verity 报错及 Root 框架版本属性", config.PROPS_DEL_VERITY_ERR === "1"),
      switchRow("PROPS_HIDE_SELINUX_PERMISSIVE", "收紧宽容态 SELinux 权限", "Permissive 下限制 /sys/fs/selinux 读取并保护日志", config.PROPS_HIDE_SELINUX_PERMISSIVE === "1"),
      foldCard("adv-boothash", {
        title: "VerifiedBootHash",
        tag: runtime.boot_hash_set ? `<span class="tag ok">已自定义</span>` : `<span class="tag">默认</span>`,
        sub: "第三方 ROM 或检测提示缺失时自定义",
        body: `<div class="fold-pad">
          <input id="inp-boot-hash" class="text-input mono" type="text" placeholder="输入 64 位十六进制 SHA-256" autocomplete="off" autocapitalize="off" spellcheck="false">
          <div class="btn-row">
            <button type="button" class="btn btn-filled" data-action="save-boot-hash">保存</button>
            ${runtime.boot_hash_set ? `<button type="button" class="btn btn-outlined" data-action="clear-boot-hash">清除</button>` : ""}
          </div>
        </div>`
      })
    ].join("");

    // 2. Kernel SUSFS & Engine Arbitration (both collapsible)
    const unameMode = config.SUSFS_SPOOF_UNAME || "auto";
    const susBody = [
      !runtime.susfs_active ? `<div class="fold-pad"><div class="note-box">当前由 NoHello 接管挂载隔离，以下参数仅对 SUSFS 内核生效。</div></div>` : "",
      switchRow("SUSFS_HIDE_MOUNTS", "隐藏模块挂载点", "对非 Root 应用隐藏模块相关的挂载记录", config.SUSFS_HIDE_MOUNTS === "1"),
      switchRow("SUSFS_SPOOF_CMDLINE", "修正启动参数", "修正 /proc/cmdline 与 bootconfig 中的解锁标记", config.SUSFS_SPOOF_CMDLINE === "1"),
      switchRow("SUSFS_TRY_UMOUNT", "应用卸载列表", "开机加载 susfs/try_umount.txt 中的路径", config.SUSFS_TRY_UMOUNT === "1"),
      switchRow("SUSFS_HIDE_LOOPS", "隐藏 Loop 设备", "隐藏非系统分区的 loop 块设备挂载", config.SUSFS_HIDE_LOOPS === "1"),
      switchRow("SUSFS_AVC_SPOOF", "屏蔽 AVC 审计日志", "避免通过 SELinux 审计记录暴露 su 域", config.SUSFS_AVC_SPOOF === "1"),
      `<div class="item item-col">
        <div class="copy">
          <div class="title">内核版本标识（uname）</div>
          <div class="sub">自动模式清理 -dirty、-ksu 后缀，原厂内核不变</div>
        </div>
        ${segGroup("data-seg-key", "SUSFS_SPOOF_UNAME", unameMode, [["auto", "自动"], ["1", "自定义"], ["0", "关闭"]], "内核版本标识处理")}
      </div>`,
      unameMode === "1" ? `<div class="item item-col">
        <div class="field-grid">
          <div class="field">
            <label for="inp-uname-rel">内核版本号（release）</label>
            <input id="inp-uname-rel" class="text-input mono" type="text" value="${esc(config.SUSFS_UNAME_RELEASE)}" placeholder="default">
          </div>
          <div class="field">
            <label for="inp-uname-ver">构建信息（version）</label>
            <input id="inp-uname-ver" class="text-input mono" type="text" value="${esc(config.SUSFS_UNAME_VERSION)}" placeholder="default">
          </div>
        </div>
        <div class="btn-row">
          <button type="button" class="btn btn-filled" data-action="save-uname">保存</button>
        </div>
      </div>` : ""
    ].join("");

    const modeLabel = (v) => (v === "auto" ? "自动" : (v === "1" ? "强制启用" : "停用"));
    const arbOverridden = config.ENABLE_SUSFS !== "auto" || config.ENABLE_NOHELLO !== "auto";
    const arbBody = [
      `<div class="item item-col">
        <div class="copy">
          <div class="title">SUSFS 内核隐藏</div>
          <div class="sub">${runtime.susfs_active ? `内核已集成 (${runtime.susfs_version})` : "当前内核未集成 SUSFS，自动模式将跳过"}</div>
        </div>
        ${segGroup("data-seg-comp", "susfs", config.ENABLE_SUSFS, [["auto", "自动"], ["1", "启用"], ["0", "停用"]], "SUSFS 策略")}
      </div>`,
      `<div class="item item-col ${zOff ? "is-dimmed" : ""}">
        <div class="copy">
          <div class="title">NoHello 挂载隔离</div>
          <div class="sub">${zOff ? "依赖 ReZygisk" : (runtime.nohello_effective ? "当前运行中" : "SUSFS 生效时自动让位")}</div>
        </div>
        ${segGroup("data-seg-comp", "nohello", config.ENABLE_NOHELLO, [["auto", "自动"], ["1", "启用"], ["0", "停用"]], "NoHello 策略")}
      </div>`
    ].join("");

    const lkm = runtime.lkm_patch || {};
    const lkmSupported = Boolean(lkm.supported);
    const lkmActive = Boolean(lkm.supported && lkm.enabled && lkm.hook_active);
    let lkmTag = `<span class="tag">未启用</span>`;
    let lkmSub = lkm.reason || "仅支持官方 KernelSU LKM";
    if (lkmActive) {
      lkmTag = `<span class="tag ok">已生效 · ${lkm.hidden_count || 0} 项</span>`;
      lkmSub = `已在内核层屏蔽黑名单进程反查`;
    } else if (lkmSupported) {
      lkmTag = `<span class="tag">已暂停</span>`;
      lkmSub = `内核增强已就绪 · 当前已暂停`;
    } else if (lkm.eligible) {
      lkmTag = `<span class="tag">可启用</span>`;
      lkmSub = `在内核层隐藏黑名单应用的运行进程`;
    }

    let lkmBody = "";
    if (lkmSupported) {
      lkmBody = [
        switchRow("ENABLE_LKM_UID_HIDE", "拦截进程 UID 探测", "阻止非 Root 应用探测已隐藏的后台进程，改动即时生效", config.ENABLE_LKM_UID_HIDE !== "0"),
        `<div class="fold-pad">
          <div class="note-box">自动隐藏已安装黑名单应用及 KernelSU 管理器进程。</div>
          <div class="btn-row">
            <button type="button" class="btn btn-tonal" data-action="hma-sync">同步规则</button>
            ${lkm.can_restore ? `<button type="button" class="btn btn-outlined" data-action="lkm-restore">还原官方版本</button>` : ""}
          </div>
        </div>`
      ].join("");
    } else if (lkm.eligible) {
      lkmBody = `<div class="fold-pad">
        <div class="note-box">使用 EnvShield 的 kernelsu.ko 修补 ${esc(lkm.partition || "init_boot")}，不影响官方管理器，可随时还原官方版本。</div>
        <div class="btn-row">
          <button type="button" class="btn btn-filled" data-action="lkm-apply">修补并启用</button>
        </div>
      </div>`;
    } else {
      lkmBody = `<div class="fold-pad">
        <div class="note-box">${esc(lkm.reason || "当前环境不满足官方 LKM 修补条件。")}</div>
        ${lkm.can_restore ? `<div class="btn-row"><button type="button" class="btn btn-outlined" data-action="lkm-restore">还原官方版本</button></div>` : ""}
      </div>`;
    }

    document.getElementById("adv-kernel").innerHTML = [
      foldCard("adv-lkm-uid", {
        icon: ICONS.shieldOk,
        iconCls: lkmActive ? "is-ok" : "",
        title: "进程 UID 隐藏",
        tag: lkmTag,
        sub: lkmSub,
        body: lkmBody,
        defaultOpen: lkmSupported
      }),
      foldCard("adv-susfs", {
        icon: ICONS.kernel,
        iconCls: runtime.susfs_active ? "is-ok" : "",
        title: "SUSFS 内核参数",
        tag: runtime.susfs_active ? `<span class="tag ok">${esc(runtime.susfs_version)}</span>` : `<span class="tag">标准内核</span>`,
        sub: runtime.susfs_active ? "挂载隐藏、启动参数与 uname 细项" : "当前内核未集成，可展开预先配置",
        body: susBody,
        defaultOpen: runtime.susfs_active
      }),
      foldCard("adv-arbitration", {
        icon: ICONS.mount,
        iconCls: arbOverridden ? "is-warn" : "",
        title: "SUSFS / NoHello 仲裁策略",
        sub: `SUSFS ${modeLabel(config.ENABLE_SUSFS)} · NoHello ${modeLabel(config.ENABLE_NOHELLO)}`,
        body: arbBody,
        defaultOpen: arbOverridden
      })
    ].join("");

    // 3. Collapsible Rule Files (7 files -> direct Rule Editor)
    document.getElementById("adv-rules").innerHTML = foldCard("adv-rules-list", {
      icon: ICONS.file,
      title: "规则文件",
      tag: `<span class="tag">${RULE_ITEMS.length} 份</span>`,
      sub: "黑名单、TEESimulator、NoHello 与 SUSFS 规则",
      body: RULE_ITEMS.map((r) => `
        <button type="button" class="row-btn" data-edit-rule="${r.id}">
          <div class="copy">
            <div class="title">${esc(r.title)} <span class="tag">${esc(r.effect)}</span></div>
            <div class="sub mono">${esc(r.sub)}</div>
          </div>
          <span class="chevron">${ICONS.chevron}</span>
        </button>`).join("")
    });

    // 4. More: Credits + Repository Link
    document.getElementById("adv-more").innerHTML = [
      `<button type="button" class="row-btn" id="btn-open-credits">
        <div class="item-main">
          <span class="lead-icon">${ICONS.heart}</span>
          <div class="copy">
            <div class="title">开源致谢与许可</div>
            <div class="sub">MIT 协议 · 8 个上游组件</div>
          </div>
        </div>
        <span class="chevron">${ICONS.chevron}</span>
      </button>`,
      `<a class="row-btn" id="btn-open-repo" href="${REPO_URL}" target="_blank" rel="noopener noreferrer">
        <div class="item-main">
          <span class="lead-icon">${ICONS.repo}</span>
          <div class="copy">
            <div class="title">EnvShield 项目地址</div>
            <div class="sub mono">gitee.com/PYLinTech/EnvShield</div>
          </div>
        </div>
        <span class="chevron">${ICONS.external}</span>
      </a>`
    ].join("");
  }

  // ── Core Module Detail Sheets (Opened from Tab 2 Left Side) ─────────────────
  function renderDetailSheet(id) {
    if (!state) return;
    const { config, runtime } = state;
    const titleEl = document.getElementById("detail-sheet-title");
    const subEl = document.getElementById("detail-sheet-sub");
    const bodyEl = document.getElementById("detail-sheet-body");
    const drafts = snapshotDrafts();

    if (id === "hma") {
      const hmaOn = config.ENABLE_ZYGISK === "1" && config.ENABLE_HMA === "1";
      const riskyApps = Array.isArray(runtime.risky_apps) ? runtime.risky_apps : [];
      const showRisky = riskyApps.length > 0 && (config.AUTO_HMA_CONFIG !== "1" || runtime.hma_mode === "user");
      titleEl.textContent = "应用列表隐藏";
      subEl.textContent = !hmaOn
        ? "HMA-OSS · 已停用"
        : (runtime.hma_mode === "auto" ? `HMA-OSS · 自动覆盖 ${runtime.hma_scope_count || 0} 个应用` : "HMA-OSS · 手动规则");
      bodyEl.innerHTML = `
        <div class="group">
          ${switchRow("AUTO_HMA_CONFIG", "自动维护隐藏规则", "开机同步黑名单与新装应用，手动修改后让位", config.AUTO_HMA_CONFIG === "1")}
          <button type="button" class="row-btn" data-edit-rule="hma_blacklist">
            <div class="copy">
              <div class="title">自定义黑名单</div>
              <div class="sub">追加需隐藏的包名，保存后即时同步</div>
            </div>
            <span class="chevron">${ICONS.chevron}</span>
          </button>
          <div class="item">
            <div class="copy">
              <div class="title">HMA-OSS 独立应用</div>
              <div class="sub">${runtime.hma_manager_installed ? "已安装，可按应用精细配置" : "需逐个应用微调规则时安装"}</div>
            </div>
            <button type="button" class="btn btn-tonal" data-install="hma">${runtime.hma_manager_installed ? "更新" : "安装"}</button>
          </div>
        </div>
        ${showRisky ? `<div class="group"><div class="item item-col">
          <div class="copy">
            <div class="title">已安装的黑名单应用 <span class="tag warn">${riskyApps.length} 个</span></div>
            <div class="sub">当前为手动规则，可复制包名导入，或恢复自动规则</div>
          </div>
          <div class="pkg-list">${riskyApps.map((pkg) => `<div class="pkg-row"><span class="pkg-name mono">${esc(pkg)}</span></div>`).join("")}</div>
          <div class="btn-row">
            <button type="button" class="btn btn-tonal" data-copy-risky="1">复制包名</button>
            <button type="button" class="btn btn-outlined" data-action="hma-sync-force" ${hmaOn ? "" : "disabled"}>恢复自动规则</button>
          </div>
        </div></div>` : ""}
        <div class="sheet-cta">
          ${runtime.hma_manager_installed
            ? `<button type="button" class="btn btn-filled" data-action="open-hma">打开 HMA-OSS</button>`
            : `<button type="button" class="btn btn-filled" data-action="hma-sync" ${hmaOn ? "" : "disabled"}>立即同步规则</button>`}
        </div>`;
    } else if (id === "pif") {
      const pifOn = config.ENABLE_ZYGISK === "1" && config.ENABLE_PIF === "1";
      const spMode = runtime.pif_spoof_provider === "0" ? "协同 keybox" : "基础伪装";
      const strongRow = runtime.teesim_keybox
        ? `<div class="item">
            <div class="copy">
              <div class="title">关闭 Provider 模拟</div>
              <div class="sub">检测到有效 keybox.xml，拉取时将自动关闭</div>
            </div>
            <span class="tag ok">已协同</span>
          </div>`
        : `<div class="item">
            <div class="copy">
              <div class="title">关闭 Provider 模拟</div>
              <div class="sub">搭配有效 keybox 使用时跳过软件签名模拟</div>
            </div>
            <button type="button" class="switch" role="switch" aria-checked="${pifStrong ? "true" : "false"}" aria-label="关闭 Provider 模拟" data-pif-flag="strong"></button>
          </div>`;
      titleEl.textContent = "Play Integrity";
      subEl.textContent = runtime.pif_configured
        ? `${runtime.pif_model || "自定义机型"} · ${runtime.pif_patch || "未知补丁"} · ${spMode}`
        : "PlayIntegrityFork · 尚未获取指纹";
      bodyEl.innerHTML = `
        <div class="group">
          ${switchRow("AUTO_PIF_FETCH", "首次开机自动拉取", "未配置指纹时联网获取，存在 keybox 时自动协同", config.AUTO_PIF_FETCH === "1")}
          ${strongRow}
          <div class="item">
            <div class="copy">
              <div class="title">匹配本机机型</div>
              <div class="sub">拉取指纹时优先贴近当前设备型号</div>
            </div>
            <button type="button" class="switch" role="switch" aria-checked="${pifMatch ? "true" : "false"}" aria-label="匹配本机机型" data-pif-flag="match"></button>
          </div>
        </div>
        <div class="sheet-cta">
          <button type="button" class="btn btn-filled" data-action="pif-fetch" ${pifOn ? "" : "disabled"}>更新指纹</button>
          <button type="button" class="btn btn-outlined" data-action="kill-pi">重启 GMS 服务</button>
        </div>`;
    } else if (id === "tee") {
      const teeOff = config.ENABLE_TEESIM !== "1";
      const tsApps = Array.isArray(runtime.teesim_apps) ? runtime.teesim_apps : [];
      const tsList = tsApps.length > 0
        ? `<div class="pkg-list">${tsApps.map((pkg) => `<div class="pkg-row"><span class="pkg-name mono">${esc(pkg)}</span><button type="button" class="pkg-del" data-teesim-rm="${esc(pkg)}" aria-label="移除 ${esc(pkg)}" ${teeOff ? "disabled" : ""}>${ICONS.close}</button></div>`).join("")}</div>`
        : `<div class="sub">尚未添加目标应用</div>`;
      titleEl.textContent = "密钥证明";
      subEl.textContent = teeOff
        ? "TEESimulator · 已停用"
        : `TEESimulator · ${runtime.teesim_running ? "运行中" : "未运行"} · ${runtime.teesim_keybox ? "已加载 keybox" : "默认兼容"}`;
      bodyEl.innerHTML = `
        <div class="group">
          ${switchRow("AUTO_TEESIM_SCOPE", "自动扩展证明范围", "检测到有效 keybox.xml 时自动补充检测应用", config.AUTO_TEESIM_SCOPE === "1")}
          <div class="item item-col">
            <div class="copy">
              <div class="title">证书路径</div>
              <div class="sub">放入自备 keybox.xml 后重载服务生效</div>
            </div>
            <div class="path-row">
              <code>/data/adb/teesim/keybox.xml</code>
              <button type="button" class="path-copy" data-copy="/data/adb/teesim/keybox.xml">复制</button>
            </div>
          </div>
          <div class="item item-col">
            <div class="scope-box">
              <div class="scope-label">目标应用（${tsApps.length}）</div>
              ${tsList}
              <div class="inline-row">
                <input id="inp-teesim-pkg" class="text-input mono" type="text" placeholder="输入包名，如 com.bank.app" autocomplete="off" autocapitalize="off" spellcheck="false" ${teeOff ? "disabled" : ""}>
                <button type="button" class="btn btn-tonal" data-action="teesim-add" ${teeOff ? "disabled" : ""}>添加</button>
              </div>
            </div>
          </div>
        </div>
        <div class="sheet-cta">
          <button type="button" class="btn btn-filled" data-action="restart-daemons" ${teeOff ? "disabled" : ""}>重载服务</button>
          <button type="button" class="btn btn-outlined" data-edit-rule="teesim_config">编辑 config.json</button>
        </div>`;
    } else if (id === "vector") {
      const vecOn = config.ENABLE_ZYGISK === "1" && config.ENABLE_VECTOR === "1";
      const d2oOn = config.VECTOR_DEX2OAT_GUARD !== "0";
      const d2oSub = !d2oOn
        ? "已关闭，按 Vector 默认策略对所有应用禁用内联"
        : (runtime.dex2oat_all_apps
          ? "检测到含自动纳入模块，当前暂不跳过内联限制"
          : `仅对系统框架与 ${runtime.dex2oat_scope_count || 0} 个作用域应用禁用内联，其余保持原厂 ODEX`);
      titleEl.textContent = "Vector 框架";
      subEl.textContent = vecOn
        ? (runtime.vector_running ? "运行中" : "未运行")
        : "已停用";
      bodyEl.innerHTML = `
        <div class="group">
          ${switchRow("VECTOR_DEX2OAT_GUARD", "非作用域应用纯净编译", d2oSub, d2oOn)}
          <div class="item">
            <div class="copy">
              <div class="title">独立管理应用</div>
              <div class="sub">${runtime.vector_manager_installed ? "已安装桌面端" : "需要桌面图标时安装"}</div>
            </div>
            <button type="button" class="btn btn-tonal" data-install="vector">${runtime.vector_manager_installed ? "更新" : "安装"}</button>
          </div>
        </div>
        <div class="sheet-cta">
          <button type="button" class="btn btn-filled" data-action="open-vector" ${vecOn ? "" : "disabled"}>${runtime.vector_manager_installed ? "打开 Vector" : "内置入口打开"}</button>
        </div>`;
    }

    restoreDrafts(drafts);
  }

  function openDetail(id) {
    activeDetail = id;
    renderDetailSheet(id);
    openSheet("detail-sheet-backdrop");
  }

  function renderActiveTab(force = false) {
    if (!state) return;
    if (!force && renderedGen[currentTab] === stateGen) return;
    const drafts = currentTab === "advanced" ? snapshotDrafts() : null;
    if (currentTab === "overview") renderOverview(state);
    else if (currentTab === "protect") renderProtect(state);
    else if (currentTab === "advanced") renderAdvanced(state);
    if (drafts) restoreDrafts(drafts);
    renderedGen[currentTab] = stateGen;
  }

  function flashTarget(el) {
    if (!el) return;
    el.classList.remove("is-flash");
    void el.offsetWidth;
    el.classList.add("is-flash");
    const clear = () => el.classList.remove("is-flash");
    el.addEventListener("animationend", clear, { once: true });
    setTimeout(clear, 1600);
  }

  function switchTab(tab, openFoldId = "") {
    hideVScroll();
    if (openFoldId) foldState[openFoldId] = true;
    if (tab !== currentTab) {
      currentTab = tab;
      document.querySelectorAll(".tab-panel").forEach((el) => {
        el.hidden = el.dataset.panel !== tab;
      });
      document.querySelectorAll(".nav-btn").forEach((btn) => {
        const active = btn.dataset.tab === tab;
        btn.classList.toggle("is-active", active);
        if (active) btn.setAttribute("aria-current", "page");
        else btn.removeAttribute("aria-current");
      });
      renderActiveTab(Boolean(openFoldId));
    } else if (openFoldId) {
      renderActiveTab(true);
    }
    const scroller = document.getElementById("main-scroll");
    if (openFoldId) {
      requestAnimationFrame(() => {
        const target = document.querySelector(`details[data-fold="${openFoldId}"]`) || document.getElementById(openFoldId);
        if (!target) return;
        target.scrollIntoView({ behavior: "smooth", block: "center" });
        setTimeout(() => flashTarget(target), 120);
      });
    } else if (scroller) {
      scroller.scrollTop = 0;
      document.getElementById("top-bar")?.classList.remove("is-scrolled");
    }
  }

  function showGate(msg) {
    document.getElementById("app-shell").hidden = true;
    document.getElementById("env-error-detail").textContent = msg;
    document.getElementById("env-error").hidden = false;
  }

  function showApp() {
    document.getElementById("env-error").hidden = true;
    document.getElementById("app-shell").hidden = false;
  }

  const SHEET_ORDER = ["rule-sheet-backdrop", "log-sheet-backdrop", "credits-sheet-backdrop", "detail-sheet-backdrop"];

  function openSheet(backdropId, focusId) {
    hideVScroll();
    const trigger = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    if (trigger) triggerStack.push({ backdropId, el: trigger });
    const el = document.getElementById(backdropId);
    if (!el) return;
    el.hidden = false;
    if (focusId) requestAnimationFrame(() => document.getElementById(focusId)?.focus());
  }

  function closeSheet(backdropId, force = false) {
    if (backdropId === "rule-sheet-backdrop" && !force) {
      const editor = document.getElementById("rule-editor");
      if (editor && !editor.disabled && editor.value !== ruleSavedText && !ruleCloseArmed) {
        ruleCloseArmed = true;
        notify("内容尚未保存，再次点击关闭将放弃修改");
        return false;
      }
    }
    hideVScroll();
    const el = document.getElementById(backdropId);
    if (el) el.hidden = true;
    if (backdropId === "rule-sheet-backdrop") ruleCloseArmed = false;
    if (backdropId === "detail-sheet-backdrop") activeDetail = "";
    for (let i = triggerStack.length - 1; i >= 0; i--) {
      if (triggerStack[i].backdropId === backdropId) {
        const [{ el: prev }] = triggerStack.splice(i, 1);
        if (prev && document.contains(prev)) prev.focus();
        break;
      }
    }
    return true;
  }

  function closeTopSheet() {
    for (const id of SHEET_ORDER) {
      if (!document.getElementById(id)?.hidden) {
        closeSheet(id, false);
        return;
      }
    }
  }

  function renderLogView() {
    const view = document.getElementById("log-content");
    const countEl = document.getElementById("log-count");
    const q = (document.getElementById("inp-log-search")?.value || "").trim().toLowerCase();
    const lines = rawLogs ? rawLogs.split("\n").filter(Boolean) : [];
    if (!q) {
      view.textContent = rawLogs || "（暂无日志）";
      if (countEl) countEl.textContent = `${lines.length} 条`;
      view.scrollTop = view.scrollHeight;
      return;
    }
    const matched = lines.filter((l) => l.toLowerCase().includes(q));
    view.textContent = matched.length > 0 ? matched.join("\n") : `未找到包含「${q}」的日志`;
    if (countEl) countEl.textContent = `${matched.length} / ${lines.length}`;
    view.scrollTop = view.scrollHeight;
  }

  async function fetchLogs(tag = logTag) {
    logTag = tag;
    document.querySelectorAll("#log-filters .chip").forEach((b) => {
      const sel = b.dataset.logTag === tag;
      b.classList.toggle("is-selected", sel);
      b.setAttribute("aria-pressed", sel ? "true" : "false");
    });
    const view = document.getElementById("log-content");
    view.textContent = "正在读取…";
    try {
      const res = await envctl(["logs", "150", tag], 10000);
      rawLogs = res.log || "";
      renderLogView();
    } catch (err) {
      rawLogs = "";
      view.textContent = `读取失败：${err.message}`;
    }
  }

  function openLogsSheet() {
    openSheet("log-sheet-backdrop", "inp-log-search");
    fetchLogs(logTag);
  }

  function updateRuleMeta() {
    const metaEl = document.getElementById("rule-sheet-meta");
    const editor = document.getElementById("rule-editor");
    const saveBtn = document.getElementById("btn-rule-save");
    const importBtn = document.getElementById("btn-rule-import");
    if (!metaEl || !editor) return;
    const text = editor.value || "";
    const bytes = new TextEncoder().encode(text).length;
    const lines = text ? text.split("\n").length : 0;
    const kb = (bytes / 1024).toFixed(1);
    const over = bytes > RULE_MAX_BYTES;
    const dirty = !editor.disabled && text !== ruleSavedText;
    ruleCloseArmed = false;
    metaEl.textContent = `${lines} 行 · ${kb} / 32 KB${dirty ? " · 未保存" : ""}`;
    metaEl.classList.toggle("is-dirty", dirty && !over);
    metaEl.classList.toggle("is-over", over);
    if (saveBtn) saveBtn.disabled = over || editor.disabled;
    if (importBtn) importBtn.disabled = editor.disabled;
  }

  async function openRuleEditor(ruleId) {
    const meta = RULE_ITEMS.find((r) => r.id === ruleId);
    activeRuleId = ruleId;
    ruleSavedText = "";
    ruleCloseArmed = false;
    document.getElementById("rule-sheet-title").textContent = meta ? meta.title : "编辑规则";
    const pathEl = document.getElementById("rule-sheet-path");
    pathEl.textContent = meta ? meta.sub : "";
    pathEl.title = meta ? meta.sub : "";
    document.getElementById("rule-sheet-hint").textContent = meta ? meta.hint : "";
    const editor = document.getElementById("rule-editor");
    editor.value = "正在读取…";
    editor.disabled = true;
    updateRuleMeta();
    openSheet("rule-sheet-backdrop", "rule-editor");
    try {
      const res = await envctl(["rule-get", ruleId], 10000);
      const fullPath = res.path || (meta?.sub || "");
      pathEl.textContent = fullPath;
      pathEl.title = fullPath;
      ruleSavedText = res.content || "";
      editor.value = ruleSavedText;
    } catch (err) {
      ruleSavedText = "";
      editor.value = "";
      notify(`读取失败：${err.message}`);
    } finally {
      editor.disabled = false;
      updateRuleMeta();
    }
  }

  function openCredits() {
    const list = document.getElementById("credits-list");
    const modVer = state?.module?.version || "";
    if (list.dataset.built !== modVer) {
      list.innerHTML = CREDITS.map((c) => {
        const ver = c.ver || modVer;
        return `
        <div class="credit-row">
          <div class="copy">
            <div class="title">${esc(c.name)}${ver ? ` <span class="ver-badge">${esc(ver)}</span>` : ""}</div>
            <div class="sub">${esc(c.author)} · ${esc(c.role)}</div>
          </div>
          <span class="tag ok">${esc(c.license)}</span>
        </div>`;
      }).join("");
      list.dataset.built = modVer;
    }
    openSheet("credits-sheet-backdrop");
  }

  async function loadStatus(silent = false) {
    if (inflightLoad) return inflightLoad;
    const seq = ++reqSeq;
    inflightLoad = (async () => {
      try {
        const data = await envctl(["status-json"], 15000);
        showApp();
        applyState(data, seq);
        if (!silent) notify("已刷新");
      } catch (err) {
        if (!state) showGate(`无法读取模块状态：${err.message}`);
        else notify(`刷新失败：${err.message}`);
      } finally {
        inflightLoad = null;
      }
    })();
    return inflightLoad;
  }

  async function runAction(args, timeoutMs = 20000, fallbackMsg = "已保存") {
    const seq = ++reqSeq;
    try {
      const res = await envctl(args, timeoutMs);
      if (res.state) applyState(res.state, seq);
      notify(res.message || fallbackMsg);
      return res;
    } catch (err) {
      notify(err.message || "操作失败");
      return null;
    }
  }

  // Events
  document.addEventListener("toggle", (ev) => {
    const el = ev.target;
    if (el instanceof HTMLDetailsElement && el.dataset.fold) {
      foldState[el.dataset.fold] = el.open;
      el.querySelector("summary")?.setAttribute("aria-expanded", el.open ? "true" : "false");
      hideVScroll();
    }
  }, true);

  document.addEventListener("scroll", (ev) => {
    const el = ev.target;
    if (!(el instanceof HTMLElement)) return;
    if (el.id === "main-scroll") {
      document.getElementById("top-bar")?.classList.toggle("is-scrolled", el.scrollTop > 4);
    }
    if (el.scrollHeight > el.clientHeight + 2) scheduleVScroll(el);
  }, { capture: true, passive: true });

  window.addEventListener("resize", hideVScroll, { passive: true });

  const vsThumb = document.getElementById("vscroll-thumb");
  if (vsThumb) {
    vsThumb.addEventListener("pointerenter", () => clearTimeout(vsHideTimer));
    vsThumb.addEventListener("pointerleave", () => {
      if (!vsDrag && vsEl) syncVScroll(vsEl);
    });
    vsThumb.addEventListener("pointerdown", (ev) => {
      if (!vsEl) return;
      ev.preventDefault();
      const bar = document.getElementById("vscroll");
      const trackH = bar ? bar.getBoundingClientRect().height : 0;
      const thumbH = vsThumb.getBoundingClientRect().height;
      const avail = Math.max(1, trackH - thumbH);
      vsDrag = {
        el: vsEl,
        startY: ev.clientY,
        startTop: vsEl.scrollTop,
        maxScroll: Math.max(1, vsEl.scrollHeight - vsEl.clientHeight),
        avail
      };
      bar?.classList.add("is-dragging", "is-visible");
      clearTimeout(vsHideTimer);
      vsThumb.setPointerCapture?.(ev.pointerId);
    });
    vsThumb.addEventListener("pointermove", (ev) => {
      if (!vsDrag) return;
      const dy = ev.clientY - vsDrag.startY;
      vsDrag.el.scrollTop = vsDrag.startTop + (dy / vsDrag.avail) * vsDrag.maxScroll;
    });
    const endDrag = () => {
      if (!vsDrag) return;
      const el = vsDrag.el;
      vsDrag = null;
      document.getElementById("vscroll")?.classList.remove("is-dragging");
      syncVScroll(el);
    };
    vsThumb.addEventListener("pointerup", endDrag);
    vsThumb.addEventListener("pointercancel", endDrag);
  }

  document.addEventListener("keydown", (ev) => {
    if (ev.key === "Escape") closeTopSheet();
    else if (ev.key === "Enter" && ev.target?.id === "inp-teesim-pkg") {
      ev.preventDefault();
      document.querySelector('[data-action="teesim-add"]')?.click();
    } else if (ev.key === "Enter" && ev.target?.id === "inp-boot-hash") {
      ev.preventDefault();
      document.querySelector('[data-action="save-boot-hash"]')?.click();
    }
  });

  document.addEventListener("click", async (ev) => {
    const closeId = ev.target.closest("[data-close-sheet]")?.dataset.closeSheet;
    if (closeId) { closeSheet(closeId); return; }
    if (ev.target.classList.contains("sheet-backdrop")) { closeSheet(ev.target.id); return; }

    if (ev.target.closest("#btn-env-logs")) { openLogsSheet(); return; }
    if (ev.target.closest("#btn-open-credits")) { openCredits(); return; }
    const repoLink = ev.target.closest("#btn-open-repo");
    if (repoLink && /Android/i.test(navigator.userAgent) && hasKsu()) {
      ev.preventDefault();
      try {
        const res = await ksuExec(`am start -a android.intent.action.VIEW -d ${shQuote(REPO_URL)}`, {}, 8000);
        if (res.errno !== 0) window.open(REPO_URL, "_blank", "noopener,noreferrer");
      } catch (_) {
        window.open(REPO_URL, "_blank", "noopener,noreferrer");
      }
      return;
    }

    const nav = ev.target.closest(".nav-btn");
    if (nav) { switchTab(nav.dataset.tab); return; }

    const gotoTab = ev.target.closest("[data-goto-tab]");
    if (gotoTab) { switchTab(gotoTab.dataset.gotoTab, gotoTab.dataset.openFold || ""); return; }

    const det = ev.target.closest("[data-open-detail]");
    if (det) { openDetail(det.dataset.openDetail); return; }

    const copyBtn = ev.target.closest("[data-copy]");
    if (copyBtn) { copyText(copyBtn.dataset.copy, "已复制"); return; }

    const copyRisky = ev.target.closest("[data-copy-risky]");
    if (copyRisky) {
      const list = Array.isArray(state?.runtime?.risky_apps) ? state.runtime.risky_apps : [];
      if (list.length > 0) copyText(list.join("\n"), `已复制 ${list.length} 个包名`);
      return;
    }

    const tsRm = ev.target.closest("[data-teesim-rm]");
    if (tsRm && !tsRm.disabled) {
      tsRm.disabled = true;
      try { await runAction(["teesim-apps", "remove", tsRm.dataset.teesimRm], 15000, "已移除"); }
      finally { tsRm.disabled = false; }
      return;
    }

    const logFilter = ev.target.closest("[data-log-tag]");
    if (logFilter) { fetchLogs(logFilter.dataset.logTag); return; }

    const ruleBtn = ev.target.closest("[data-edit-rule]");
    if (ruleBtn) { openRuleEditor(ruleBtn.dataset.editRule); return; }

    const presetBtn = ev.target.closest("[data-preset]");
    if (presetBtn && !presetBtn.disabled) {
      const p = presetBtn.dataset.preset;
      if (p !== "reset" && presetBtn.classList.contains("is-selected")) return;
      presetBtn.disabled = true;
      try { await runAction(["preset", p], 15000, "模式已切换"); }
      finally { presetBtn.disabled = false; }
      return;
    }

    const sw = ev.target.closest("[data-switch]");
    if (sw && !sw.disabled) {
      const key = sw.dataset.switch;
      const prev = sw.getAttribute("aria-checked") === "true";
      sw.setAttribute("aria-checked", prev ? "false" : "true");
      sw.disabled = true;
      try {
        const res = await runAction(["set", key, prev ? "0" : "1"], 15000, "已保存");
        if (!res) sw.setAttribute("aria-checked", prev ? "true" : "false");
      } finally {
        sw.disabled = false;
      }
      return;
    }

    const seg = ev.target.closest("[data-seg-comp], [data-seg-key], [data-adb-mode]");
    if (seg && !seg.disabled) {
      if (seg.classList.contains("is-selected")) return;
      const group = seg.closest(".seg");
      const btns = group ? Array.from(group.querySelectorAll("button")) : [seg];
      const prevSel = btns.find((b) => b.classList.contains("is-selected"));
      btns.forEach((b) => {
        const sel = b === seg;
        b.classList.toggle("is-selected", sel);
        b.setAttribute("aria-pressed", sel ? "true" : "false");
        b.disabled = true;
      });
      let args = [];
      let fallback = "已更新";
      if (seg.dataset.adbMode) {
        args = ["adb", seg.dataset.adbMode];
        fallback = "调试状态已更新";
      } else if (seg.dataset.segComp) {
        const v = seg.dataset.segVal;
        args = [v === "auto" ? "auto" : (v === "1" ? "enable" : "disable"), seg.dataset.segComp];
      } else {
        args = ["set", seg.dataset.segKey, seg.dataset.segVal];
      }
      try {
        const res = await runAction(args, 15000, fallback);
        if (!res && prevSel) {
          btns.forEach((b) => {
            const sel = b === prevSel;
            b.classList.toggle("is-selected", sel);
            b.setAttribute("aria-pressed", sel ? "true" : "false");
          });
        }
      } finally {
        btns.forEach((b) => { b.disabled = false; });
      }
      return;
    }

    const pifFlag = ev.target.closest("[data-pif-flag]");
    if (pifFlag) {
      if (pifFlag.dataset.pifFlag === "strong") pifStrong = !pifStrong;
      if (pifFlag.dataset.pifFlag === "match") pifMatch = !pifMatch;
      if (activeDetail === "pif") renderDetailSheet("pif");
      return;
    }

    const inst = ev.target.closest("[data-install]");
    if (inst && !inst.disabled) {
      inst.disabled = true;
      notify("正在安装…");
      try { await runAction(["install-manager", inst.dataset.install], 60000, "安装完成"); }
      finally { inst.disabled = false; }
      return;
    }

    const act = ev.target.closest("[data-action]");
    if (act && !act.disabled) {
      const action = act.dataset.action;
      act.disabled = true;
      try {
        if (action === "open-vector") {
          await runAction(["open-vector"], 10000, "正在打开 Vector");
        } else if (action === "open-hma") {
          await runAction(["open-hma"], 10000, "正在打开 HMA-OSS");
        } else if (action === "hma-sync") {
          await runAction(["hma-sync"], 15000, "已完成统一同步");
        } else if (action === "hma-sync-force") {
          await runAction(["hma-sync", "--force"], 15000, "已恢复自动隐藏规则");
        } else if (action === "lkm-apply" || action === "lkm-restore") {
          const isApply = action === "lkm-apply";
          const origLabel = isApply ? "修补并启用" : "还原官方版本";
          const confirmLabel = isApply ? "再次点击确认修补" : "再次点击确认还原";
          if (!act.classList.contains("is-confirm")) {
            act.classList.add("is-confirm");
            act.textContent = confirmLabel;
            act.disabled = false;
            notify(isApply ? "再次点击确认修补启动分区，重启后生效" : "再次点击确认还原官方 LKM，重启后生效");
            clearTimeout(lkmConfirmTimer);
            lkmConfirmTimer = setTimeout(() => {
              act.classList.remove("is-confirm");
              act.textContent = origLabel;
            }, 5000);
            return;
          }
          clearTimeout(lkmConfirmTimer);
          act.classList.remove("is-confirm");
          act.textContent = isApply ? "修补中…" : "还原中…";
          notify(isApply ? "正在修补启动分区…" : "正在还原官方 LKM…");
          await runAction(["lkm-patch", isApply ? "apply" : "restore"], 45000, isApply ? "修补完成，请重启生效" : "已还原官方版本，请重启生效");
        } else if (action === "teesim-add") {
          const inp = document.getElementById("inp-teesim-pkg");
          const pkg = (inp?.value || "").trim();
          if (!/^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_-]+)+$/.test(pkg) || pkg.length > 128) {
            notify("包名格式无效，例如 com.bank.app");
            return;
          }
          const res = await runAction(["teesim-apps", "add", pkg], 15000, "已添加");
          if (res && document.getElementById("inp-teesim-pkg")) {
            document.getElementById("inp-teesim-pkg").value = "";
          }
        } else if (action === "pif-fetch") {
          const args = ["pif-fetch"];
          if (pifStrong) args.push("-s");
          if (pifMatch) args.push("-m");
          notify("正在获取 Play Integrity 指纹…");
          await runAction(args, 45000, "指纹已更新");
        } else if (action === "kill-pi") {
          await runAction(["kill-pi"], 10000, "已重启 GMS 与 Play 商店进程");
        } else if (action === "restart-daemons") {
          await runAction(["restart-daemons"], 15000, "服务已重载");
        } else if (action === "disable-conflicts") {
          await runAction(["disable-conflicts"], 15000, "已处理模块冲突");
        } else if (action === "save-boot-hash") {
          const inp = document.getElementById("inp-boot-hash");
          const raw = (inp?.value || "").replace(/[^0-9a-fA-F]/g, "").toLowerCase();
          if (raw.length !== 64) {
            notify("需要 64 位十六进制 SHA-256 字符串");
            return;
          }
          const res = await runAction(["boot-hash", raw], 15000, "已保存");
          if (res && document.getElementById("inp-boot-hash")) {
            document.getElementById("inp-boot-hash").value = "";
          }
        } else if (action === "clear-boot-hash") {
          await runAction(["boot-hash", "clear"], 15000, "已清除");
        } else if (action === "save-uname") {
          const rel = (document.getElementById("inp-uname-rel")?.value || "").trim() || "default";
          const ver = (document.getElementById("inp-uname-ver")?.value || "").trim() || "default";
          await runAction(["set", "SUSFS_UNAME_RELEASE", rel, "SUSFS_UNAME_VERSION", ver], 15000, "已保存");
        }
      } finally {
        act.disabled = false;
      }
    }
  });

  document.getElementById("top-reboot-badge").addEventListener("click", showRebootNotice);
  document.getElementById("btn-refresh").addEventListener("click", () => loadStatus(false));
  document.getElementById("btn-logs").addEventListener("click", openLogsSheet);
  document.getElementById("btn-refresh-logs").addEventListener("click", async (ev) => {
    const btn = ev.currentTarget;
    btn.disabled = true;
    try { await fetchLogs(logTag); }
    finally { btn.disabled = false; }
  });
  document.getElementById("inp-log-search").addEventListener("input", renderLogView);
  document.getElementById("rule-editor").addEventListener("input", updateRuleMeta);
  document.getElementById("btn-copy-logs").addEventListener("click", () => {
    copyText(document.getElementById("log-content")?.textContent || "", "日志已复制");
  });
  document.getElementById("btn-clear-logs").addEventListener("click", async () => {
    const res = await runAction(["clear-logs"], 10000, "日志已清空");
    if (res) {
      rawLogs = "";
      renderLogView();
    }
  });
  document.getElementById("btn-rule-reset").addEventListener("click", async (ev) => {
    if (!activeRuleId) return;
    const btn = ev.currentTarget;
    btn.disabled = true;
    try {
      const seq = ++reqSeq;
      const res = await envctl(["rule-reset", activeRuleId], 10000);
      ruleSavedText = res.content || "";
      document.getElementById("rule-editor").value = ruleSavedText;
      updateRuleMeta();
      if (res.state) applyState(res.state, seq);
      notify(res.message || "已恢复默认");
    } catch (err) {
      notify(err.message || "恢复失败");
    } finally {
      btn.disabled = false;
    }
  });
  document.getElementById("btn-rule-import").addEventListener("click", () => {
    const inp = document.getElementById("inp-rule-file");
    if (!inp) return;
    inp.value = "";
    inp.click();
  });
  document.getElementById("inp-rule-file").addEventListener("change", async (ev) => {
    const file = ev.target.files?.[0];
    if (!file) return;
    if (file.size > RULE_MAX_BYTES) {
      notify("文件超出 32 KB 上限");
      return;
    }
    try {
      const raw = typeof file.text === "function"
        ? await file.text()
        : await new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload = () => resolve(String(reader.result || ""));
            reader.onerror = () => reject(new Error("读取文件失败"));
            reader.readAsText(file, "utf-8");
          });
      if (raw.includes("\u0000")) {
        notify("不支持导入二进制文件");
        return;
      }
      const normalized = raw.replace(/\r\n?/g, "\n");
      const editor = document.getElementById("rule-editor");
      editor.value = normalized;
      updateRuleMeta();
      if (activeRuleId === "teesim_config") {
        try { JSON.parse(normalized); }
        catch (_) { notify("已导入，但 JSON 格式无效，请检查后保存"); return; }
      }
      notify(`已导入 ${file.name}，确认后点击保存`);
    } catch (err) {
      notify(`导入失败：${err.message || "无法读取文件"}`);
    }
  });
  document.getElementById("btn-rule-save").addEventListener("click", async (ev) => {
    if (!activeRuleId) return;
    const btn = ev.currentTarget;
    const content = document.getElementById("rule-editor").value;
    if (new TextEncoder().encode(content).length > RULE_MAX_BYTES) {
      notify("内容超出 32 KB 上限");
      return;
    }
    if (activeRuleId === "teesim_config") {
      try { JSON.parse(content); }
      catch (_) { notify("JSON 格式无效，请检查语法"); return; }
    }
    btn.disabled = true;
    try {
      const b64 = toBase64Utf8(content);
      const res = await runAction(["rule-set", activeRuleId, b64], 15000, "已保存");
      if (res) {
        ruleSavedText = content;
        closeSheet("rule-sheet-backdrop", true);
      }
    } finally {
      btn.disabled = false;
    }
  });
  document.getElementById("btn-reboot").addEventListener("click", async (ev) => {
    const btn = ev.currentTarget;
    const label = btn.querySelector(".top-btn-label");
    if (!btn.classList.contains("is-confirm")) {
      btn.classList.add("is-confirm");
      if (label) label.textContent = "确认";
      notify("再次点击「确认」立即重启设备");
      clearTimeout(rebootTimer);
      rebootTimer = setTimeout(() => {
        btn.classList.remove("is-confirm");
        if (label) label.textContent = "重启";
      }, 4000);
      return;
    }
    clearTimeout(rebootTimer);
    btn.disabled = true;
    if (label) label.textContent = "重启中";
    await runAction(["reboot"], 5000, "正在重启…");
  });
  document.getElementById("btn-retry-init").addEventListener("click", () => {
    modDirCache = null;
    boot();
  });

  function boot() {
    if (!hasKsu()) {
      showGate("未检测到 KernelSU 运行环境，请在 KernelSU 管理器中打开。");
      return;
    }
    try {
      if (typeof window.ksu.enableEdgeToEdge === "function") window.ksu.enableEdgeToEdge(true);
    } catch (_) {}
    loadStatus(true);
  }

  boot();
})();
