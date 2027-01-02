(function () {
  var topWin = null;
  try {
    topWin = window.top;
  } catch (e) {}
  // 仅在星盾控制台内的 iframe 中接管；顶层直接打开 KeyMint 页面时仍使用 KSU 原生 ksu。
  if (!topWin || topWin === window) return;
  var bridgeExec = null;
  var bridgePkgs = null;
  try {
    bridgeExec = typeof topWin.__dfConsoleExec === "function" ? topWin.__dfConsoleExec.bind(topWin) : null;
  } catch (e) {}
  try {
    bridgePkgs = typeof topWin.__dfConsoleGetPackages === "function" ? topWin.__dfConsoleGetPackages.bind(topWin) : null;
  } catch (e) {}
  if (!bridgeExec) return;
  var nativeKsu = window.ksu;
  function quote(v) {
    return "'" + String(v).split("'").join("'" + String.fromCharCode(92) + "''") + "'";
  }
  function callCb(name, a, b, c) {
    try {
      var fn = window[name];
      if (typeof fn === "function") fn(a, b, c);
    } catch (e) {}
  }
  function normalizeOptions(v) {
    if (typeof v === "string") {
      try {
        var o = JSON.parse(v);
        return o && typeof o === "object" ? o : {};
      } catch (e) {
        return {};
      }
    }
    return v && typeof v === "object" ? v : {};
  }
  window.ksu = {
    exec: function (cmd, options, callbackName) {
      var opts = normalizeOptions(options);
      bridgeExec(String(cmd), opts).then(
        function (r) {
          callCb(callbackName, r.errno | 0, r.stdout || "", r.stderr || "");
        },
        function (e) {
          callCb(callbackName, 1, "", String((e && e.message) || e));
        }
      );
    },
    spawn: function (cmd, argsJson, optionsJson, callbackName) {
      var args = [];
      var options = normalizeOptions(optionsJson);
      try {
        args = JSON.parse(argsJson || "[]");
        if (!Array.isArray(args)) args = [];
      } catch (e) {
        args = [];
      }
      var full = quote(cmd);
      for (var i = 0; i < args.length; i++) full += " " + quote(args[i]);
      if (options && typeof options.cwd === "string" && options.cwd) {
        full = "cd " + quote(options.cwd) + " && " + full;
      }
      var proc = window[callbackName];
      bridgeExec(full, options).then(
        function (r) {
          if (!proc) return;
          try {
            if (r.stdout) proc.stdout.emit("data", r.stdout);
          } catch (e) {}
          try {
            if (r.stderr) proc.stderr.emit("data", r.stderr);
          } catch (e) {}
          try {
            proc.emit("exit", r.errno | 0);
          } catch (e) {}
        },
        function (e) {
          if (!proc) return;
          try {
            proc.stderr.emit("data", String((e && e.message) || e));
          } catch (_) {}
          try {
            proc.emit("error", e instanceof Error ? e : new Error(String(e)));
          } catch (_) {}
        }
      );
    },
    getPackagesInfo: function (json) {
      var input = typeof json === "string" ? json : JSON.stringify(json);
      if (bridgePkgs) {
        try {
          var s = bridgePkgs(input);
          if (typeof s === "string") return s;
        } catch (e) {}
      }
      if (nativeKsu && typeof nativeKsu.getPackagesInfo === "function") {
        try {
          return nativeKsu.getPackagesInfo(input);
        } catch (e) {}
      }
      return "[]";
    },
    enableEdgeToEdge: function () {},
    enableInsets: function () {}
  };
})();