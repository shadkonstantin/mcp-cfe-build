#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { spawn } from "node:child_process";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";
import {
  getConfig,
  getSaPwd,
  hydrateEnvFromDotEnv,
  redactSecrets,
} from "./config.js";
import { jsonResult, runIbcmd, runPowerShellFile } from "./run.js";

function designerRunning() {
  return new Promise((resolve) => {
    const child = spawn(
      "tasklist",
      ["/FI", "IMAGENAME eq 1cv8.exe", "/FO", "CSV", "/NH"],
      { windowsHide: true }
    );
    let out = "";
    child.stdout.on("data", (d) => {
      out += d.toString("utf8");
    });
    child.on("close", () => resolve(/"1cv8\.exe"/i.test(out)));
    child.on("error", () => resolve(false));
  });
}

function ibBaseArgs(cfg) {
  return [
    `--dbms=${cfg.dbms}`,
    `--db-server=${cfg.dbServer}`,
    `--db-name=${cfg.dbName}`,
    `--db-user=${cfg.dbUser}`,
    `--db-pwd=${getSaPwd()}`,
    `--user=${cfg.ibUser}`,
    `--password=${cfg.ibPwd}`,
  ];
}

function parseExtensionList(text) {
  const blocks = [];
  let cur = null;
  for (const line of String(text).split(/\r?\n/)) {
    const m = line.match(/^\s*([a-z0-9-]+)\s*:\s*"?(.*?)"?\s*$/i);
    if (!m) continue;
    const key = m[1].toLowerCase();
    const val = m[2];
    if (key === "name") {
      if (cur) blocks.push(cur);
      cur = { name: val };
    } else if (cur) {
      cur[key] = val;
    }
  }
  if (cur) blocks.push(cur);
  return blocks;
}

function ensureScript(cfg, key) {
  const p = cfg.scripts[key];
  if (!fs.existsSync(p)) {
    return { ok: false, error: "ScriptMissing", message: `Script not found: ${p}` };
  }
  return null;
}

const server = new McpServer({
  name: "mcp-cfe-build",
  version: "1.0.0",
});

server.tool(
  "cfe_status",
  "Preflight: paths, .dev.env, ibcmd, Designer lock, ChildObjects order.",
  {},
  async () => {
    hydrateEnvFromDotEnv();
    const cfg = getConfig();
    const designerLocked = await designerRunning();
    let order = null;
    const configXml = path.join(cfg.src, "Configuration.xml");
    if (fs.existsSync(cfg.scripts.assertOrder) && fs.existsSync(configXml)) {
      const r = await runPowerShellFile(
        cfg.scripts.assertOrder,
        ["-ConfigXml", configXml],
        { cwd: cfg.repoRoot, timeoutMs: 60_000 }
      );
      order = {
        ok: r.ok,
        ms: r.ms,
        summary: (r.stdout || "").trim().split(/\r?\n/).slice(-3).join(" | "),
      };
    }
    return jsonResult({
      ok: true,
      repoRoot: cfg.repoRoot,
      extName: cfg.extName,
      src: cfg.src,
      cfeOut: cfg.cfeOut,
      v8: cfg.v8,
      ibcmdExists: fs.existsSync(cfg.ibcmd),
      ibcmd: cfg.ibcmd,
      hasEnvFile: cfg.hasEnvFile,
      hasSaPwd: Boolean(getSaPwd()),
      scripts: {
        build: fs.existsSync(cfg.scripts.build),
        dump: fs.existsSync(cfg.scripts.dump),
        assertOrder: fs.existsSync(cfg.scripts.assertOrder),
      },
      designerLocked,
      childObjectsOrder: order,
      protectedExtensions: [...cfg.protectedExtensions],
      hints: designerLocked
        ? ["Close 1C Designer (1cv8.exe) before build/dump."]
        : [],
    });
  }
);

server.tool(
  "cfe_list",
  "List configuration extensions in the infobase via ibcmd.",
  {},
  async () => {
    hydrateEnvFromDotEnv();
    const cfg = getConfig();
    if (!fs.existsSync(cfg.ibcmd)) {
      return jsonResult({
        ok: false,
        error: "IbcmdMissing",
        message: cfg.ibcmd,
      });
    }
    if (!getSaPwd()) {
      return jsonResult({
        ok: false,
        error: "MissingSaPwd",
        message: "Set CFE_SA_PWD or TPK_SA_PWD in .dev.env",
      });
    }
    const r = await runIbcmd(
      cfg.ibcmd,
      ["infobase", "config", "extension", "list", ...ibBaseArgs(cfg)],
      { timeoutMs: 120_000 }
    );
    return jsonResult({
      ok: r.ok,
      ms: r.ms,
      extensions: parseExtensionList(r.stdout + "\n" + r.stderr),
      rawTail: redactSecrets((r.stdout || "").slice(-800)),
      error: r.ok ? undefined : r.stderr || r.stdout,
    });
  }
);

server.tool(
  "cfe_assert_order",
  "Check Configuration.xml ChildObjects type-group order (storage dump invariant).",
  {
    warnOnly: z.boolean().optional(),
    checkAlpha: z.boolean().optional(),
  },
  async ({ warnOnly, checkAlpha }) => {
    const cfg = getConfig();
    const miss = ensureScript(cfg, "assertOrder");
    if (miss) return jsonResult(miss);
    const configXml = path.join(cfg.src, "Configuration.xml");
    if (!fs.existsSync(configXml)) {
      return jsonResult({
        ok: false,
        error: "ConfigXmlMissing",
        message: configXml,
      });
    }
    const args = ["-ConfigXml", configXml];
    if (warnOnly) args.push("-WarnOnly");
    if (checkAlpha) args.push("-CheckAlpha");
    const r = await runPowerShellFile(cfg.scripts.assertOrder, args, {
      cwd: cfg.repoRoot,
      timeoutMs: 60_000,
    });
    return jsonResult({
      ok: r.ok,
      ms: r.ms,
      stdout: r.stdout.trim(),
      stderr: r.stderr.trim(),
      timedOut: r.timedOut,
    });
  }
);

server.tool(
  "cfe_build",
  "Build .cfe from XML src via ibcmd (temp UUID extension → import → save → delete). Does not replace the live extension slot.",
  {
    skipOrderCheck: z.boolean().optional(),
    warnOnlyOrder: z.boolean().optional(),
    skipKill: z.boolean().optional(),
  },
  async ({ skipOrderCheck, warnOnlyOrder, skipKill }) => {
    hydrateEnvFromDotEnv();
    const cfg = getConfig();
    const miss = ensureScript(cfg, "build");
    if (miss) return jsonResult(miss);
    if (!getSaPwd()) {
      return jsonResult({
        ok: false,
        error: "MissingSaPwd",
        message: "Set CFE_SA_PWD or TPK_SA_PWD in .dev.env",
      });
    }
    if (await designerRunning()) {
      return jsonResult({
        ok: false,
        error: "DesignerLocked",
        message: "Close Конфигуратор (1cv8.exe), then retry",
      });
    }
    const args = [];
    if (skipOrderCheck) args.push("-SkipOrderCheck");
    if (warnOnlyOrder) args.push("-WarnOnlyOrder");
    if (skipKill) args.push("-SkipKill");
    const r = await runPowerShellFile(cfg.scripts.build, args, {
      cwd: cfg.repoRoot,
      timeoutMs: 600_000,
      env: {
        ...process.env,
        CFE_REPO_ROOT: cfg.repoRoot,
        CFE_SRC: cfg.src,
        CFE_OUT: cfg.cfeOut,
        CFE_EXT_NAME: cfg.extName,
      },
    });
    const exists = fs.existsSync(cfg.cfeOut);
    return jsonResult({
      ok: r.ok && exists,
      ms: r.ms,
      cfePath: cfg.cfeOut,
      cfeBytes: exists ? fs.statSync(cfg.cfeOut).size : null,
      timedOut: r.timedOut,
      stdoutTail: (r.stdout || "").trim().split(/\r?\n/).slice(-25).join("\n"),
      stderrTail: (r.stderr || "").trim().split(/\r?\n/).slice(-15).join("\n"),
      error: r.ok ? undefined : "BuildFailed",
    });
  }
);

server.tool(
  "cfe_dump",
  "Dump extension from infobase to a folder (optional load from configuration repository first). Overwriting src requires confirm=true.",
  {
    targetDir: z.string().optional(),
    loadFromStorage: z.boolean().optional(),
    replaceSrc: z.boolean().optional(),
    confirm: z.boolean().optional(),
    skipKill: z.boolean().optional(),
  },
  async ({ targetDir, loadFromStorage, replaceSrc, confirm, skipKill }) => {
    hydrateEnvFromDotEnv();
    const cfg = getConfig();
    const miss = ensureScript(cfg, "dump");
    if (miss) return jsonResult(miss);
    if (replaceSrc && confirm !== true) {
      return jsonResult({
        ok: false,
        error: "ConfirmRequired",
        message: "replaceSrc overwrites src/. Pass confirm=true.",
      });
    }
    if (await designerRunning()) {
      return jsonResult({
        ok: false,
        error: "DesignerLocked",
        message: "Close Конфигуратор first",
      });
    }
    const args = [];
    if (replaceSrc) args.push("-ReplaceSrc");
    else args.push("-TargetDir", targetDir || "_ext_dump_proof");
    if (loadFromStorage) args.push("-LoadFromStorage");
    if (skipKill) args.push("-SkipKill");
    const r = await runPowerShellFile(cfg.scripts.dump, args, {
      cwd: cfg.repoRoot,
      timeoutMs: 900_000,
      env: { ...process.env, CFE_REPO_ROOT: cfg.repoRoot, CFE_EXT_NAME: cfg.extName },
    });
    const dest = replaceSrc
      ? cfg.src
      : path.isAbsolute(targetDir || "")
        ? targetDir
        : path.join(cfg.repoRoot, targetDir || "_ext_dump_proof");
    return jsonResult({
      ok: r.ok,
      ms: r.ms,
      targetDir: dest,
      replaceSrc: Boolean(replaceSrc),
      loadFromStorage: Boolean(loadFromStorage),
      timedOut: r.timedOut,
      stdoutTail: (r.stdout || "").trim().split(/\r?\n/).slice(-30).join("\n"),
      stderrTail: (r.stderr || "").trim().split(/\r?\n/).slice(-20).join("\n"),
      error: r.ok ? undefined : "DumpFailed",
    });
  }
);

server.tool(
  "cfe_load",
  "Load a .cfe into the infobase as a named extension. Protected slots require confirm=true.",
  {
    cfePath: z.string().optional(),
    extensionName: z.string().optional(),
    confirm: z.boolean().optional(),
  },
  async ({ cfePath, extensionName, confirm }) => {
    hydrateEnvFromDotEnv();
    const cfg = getConfig();
    const name = extensionName || cfg.extName;
    const file = cfePath || cfg.cfeOut;
    if (cfg.protectedExtensions.has(name) && confirm !== true) {
      return jsonResult({
        ok: false,
        error: "ConfirmRequired",
        message: `Refusing to load into protected extension '${name}' without confirm=true`,
        protectedExtensions: [...cfg.protectedExtensions],
      });
    }
    if (!fs.existsSync(file)) {
      return jsonResult({ ok: false, error: "CfeMissing", message: file });
    }
    if (!getSaPwd()) {
      return jsonResult({
        ok: false,
        error: "MissingSaPwd",
        message: "Set CFE_SA_PWD or TPK_SA_PWD",
      });
    }
    if (await designerRunning()) {
      return jsonResult({
        ok: false,
        error: "DesignerLocked",
        message: "Close Конфигуратор first",
      });
    }
    const r = await runIbcmd(
      cfg.ibcmd,
      ["infobase", "config", "load", ...ibBaseArgs(cfg), `--extension=${name}`, file],
      { timeoutMs: 600_000 }
    );
    return jsonResult({
      ok: r.ok,
      ms: r.ms,
      extensionName: name,
      cfePath: file,
      timedOut: r.timedOut,
      stdoutTail: (r.stdout || "").trim().split(/\r?\n/).slice(-20).join("\n"),
      stderrTail: (r.stderr || "").trim().split(/\r?\n/).slice(-20).join("\n"),
      error: r.ok ? undefined : "LoadFailed",
    });
  }
);

async function main() {
  hydrateEnvFromDotEnv();
  const transport = new StdioServerTransport();
  await server.connect(transport);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
