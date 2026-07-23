import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const PKG_ROOT = path.resolve(__dirname, "..");

const IB_USER_DEFAULT =
  "\u0410\u0434\u043C\u0438\u043D\u0438\u0441\u0442\u0440\u0430\u0442\u043E\u0440";

function loadDotEnv(filePath) {
  const out = {};
  if (!fs.existsSync(filePath)) return out;
  const text = fs.readFileSync(filePath, "utf8");
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    const i = line.indexOf("=");
    if (i < 1) continue;
    out[line.slice(0, i).trim()] = line.slice(i + 1).trim();
  }
  return out;
}

/** Prefer CFE_* env; accept TPK_* as aliases for existing project .dev.env files. */
function pick(fileEnv, ...keysAndFallback) {
  const fallback = keysAndFallback[keysAndFallback.length - 1];
  const keys = keysAndFallback.slice(0, -1);
  for (const key of keys) {
    if (process.env[key]) return process.env[key];
    if (fileEnv[key]) return fileEnv[key];
  }
  return fallback;
}

export function resolveRepoRoot() {
  if (process.env.CFE_REPO_ROOT) return path.resolve(process.env.CFE_REPO_ROOT);
  if (process.env.TPK_REPO_ROOT) return path.resolve(process.env.TPK_REPO_ROOT);
  // When MCP lives next to a 1C dump project: ../.. from tools/mcp-cfe-build
  // When standalone clone: must set CFE_REPO_ROOT to the 1C sources project
  return path.resolve(PKG_ROOT, "..", "..");
}

export function getConfig() {
  const repoRoot = resolveRepoRoot();
  const envFile = path.join(repoRoot, ".dev.env");
  const fileEnv = loadDotEnv(envFile);

  const extName = pick(
    fileEnv,
    "CFE_EXT_NAME",
    "TPK_EXT_NAME",
    "\u0430\u043B_\u0410\u0434\u0430\u043F\u0442\u0430\u0446\u0438\u044F"
  );

  const protectedRaw = pick(
    fileEnv,
    "CFE_PROTECTED_EXTENSIONS",
    "TPK_PROTECTED_EXTENSIONS",
    ""
  );
  const protectedExtensions = new Set(
    (protectedRaw
      ? protectedRaw.split(",").map((s) => s.trim()).filter(Boolean)
      : [
          extName,
          "MCP_\u0421\u0435\u0440\u0432\u0435\u0440",
          "RSVData",
        ])
  );

  const v8 = pick(fileEnv, "CFE_V8VERSION", "TPK_V8VERSION", "8.3.27.2074");
  const src = pick(fileEnv, "CFE_SRC", "TPK_SRC", path.join(repoRoot, "src"));
  const cfeOut = pick(
    fileEnv,
    "CFE_OUT",
    "TPK_CFE_OUT",
    path.join(repoRoot, `${extName}.cfe`)
  );
  const ibcmd = pick(
    fileEnv,
    "CFE_IBCMD",
    "TPK_IBCMD",
    path.join("C:\\Program Files\\1cv8", v8, "bin", "ibcmd.exe")
  );

  const scriptsDir = pick(
    fileEnv,
    "CFE_SCRIPTS_DIR",
    path.join(PKG_ROOT, "scripts")
  );

  return {
    repoRoot,
    envFile,
    hasEnvFile: fs.existsSync(envFile),
    hasSaPwd: Boolean(
      pick(fileEnv, "CFE_SA_PWD", "TPK_SA_PWD", "")
    ),
    extName,
    protectedExtensions,
    src,
    cfeOut,
    v8,
    ibcmd,
    dbms: pick(fileEnv, "CFE_DBMS", "TPK_DBMS", "MSSQLServer"),
    dbServer: pick(fileEnv, "CFE_DB_SERVER", "TPK_DB_SERVER", "localhost"),
    dbName: pick(fileEnv, "CFE_DB_NAME", "TPK_DB_NAME", "tpk_dev"),
    dbUser: pick(fileEnv, "CFE_DB_USER", "TPK_DB_USER", "sa"),
    ibUser: pick(fileEnv, "CFE_IB_USER", "TPK_IB_USER", IB_USER_DEFAULT),
    ibPwd: pick(fileEnv, "CFE_IB_PWD", "TPK_IB_PWD", ""),
    ibConnection: pick(
      fileEnv,
      "CFE_IB_CONNECTION",
      "TPK_IB_CONNECTION",
      "/Slocalhost\\tpk_dev"
    ),
    saPwdEnvKeys: ["CFE_SA_PWD", "TPK_SA_PWD"],
    scripts: {
      build: path.join(scriptsDir, "build-cfe.ps1"),
      dump: path.join(scriptsDir, "dump-ext.ps1"),
      assertOrder: path.join(scriptsDir, "assert-childobjects-order.ps1"),
    },
  };
}

export function getSaPwd() {
  const cfg = getConfig();
  const fileEnv = loadDotEnv(cfg.envFile);
  return (
    process.env.CFE_SA_PWD ||
    process.env.TPK_SA_PWD ||
    fileEnv.CFE_SA_PWD ||
    fileEnv.TPK_SA_PWD ||
    ""
  );
}

export function redactSecrets(text) {
  if (!text) return text;
  let s = String(text);
  const cfg = getConfig();
  const fileEnv = loadDotEnv(cfg.envFile);
  const keys = [
    "CFE_SA_PWD",
    "TPK_SA_PWD",
    "CFE_STORAGE_PWD",
    "TPK_STORAGE_PWD",
    "CFE_IB_PWD",
    "TPK_IB_PWD",
  ];
  for (const key of keys) {
    const val = process.env[key] || fileEnv[key];
    if (val && val.length > 0) s = s.split(val).join("***");
  }
  return s;
}

export function hydrateEnvFromDotEnv() {
  const cfg = getConfig();
  if (!cfg.hasEnvFile) return;
  const raw = fs.readFileSync(cfg.envFile, "utf8");
  for (const line of raw.split(/\r?\n/)) {
    const t = line.trim();
    if (!t || t.startsWith("#")) continue;
    const i = t.indexOf("=");
    if (i < 1) continue;
    const k = t.slice(0, i).trim();
    const v = t.slice(i + 1).trim();
    if (!process.env[k]) process.env[k] = v;
  }
}
