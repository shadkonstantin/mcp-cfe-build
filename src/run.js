import { spawn } from "node:child_process";
import { redactSecrets } from "./config.js";

export function runPowerShellFile(scriptPath, args = [], options = {}) {
  const { cwd, timeoutMs = 600_000, env = process.env } = options;
  const psArgs = [
    "-NoProfile",
    "-NonInteractive",
    "-ExecutionPolicy",
    "Bypass",
    "-File",
    scriptPath,
    ...args,
  ];

  return new Promise((resolve) => {
    const started = Date.now();
    const child = spawn("powershell.exe", psArgs, {
      cwd,
      env,
      windowsHide: true,
    });
    let stdout = "";
    let stderr = "";
    let killed = false;
    const timer = setTimeout(() => {
      killed = true;
      child.kill();
    }, timeoutMs);

    child.stdout.on("data", (d) => {
      stdout += d.toString("utf8");
    });
    child.stderr.on("data", (d) => {
      stderr += d.toString("utf8");
    });
    child.on("error", (err) => {
      clearTimeout(timer);
      resolve({
        ok: false,
        code: -1,
        timedOut: false,
        ms: Date.now() - started,
        stdout: redactSecrets(stdout),
        stderr: redactSecrets(stderr + "\n" + String(err.message)),
      });
    });
    child.on("close", (code) => {
      clearTimeout(timer);
      resolve({
        ok: !killed && code === 0,
        code,
        timedOut: killed,
        ms: Date.now() - started,
        stdout: redactSecrets(stdout),
        stderr: redactSecrets(stderr),
      });
    });
  });
}

export function runIbcmd(ibcmdPath, args, options = {}) {
  const { timeoutMs = 120_000, env = process.env } = options;
  return new Promise((resolve) => {
    const started = Date.now();
    const child = spawn(ibcmdPath, args, { env, windowsHide: true });
    let stdout = "";
    let stderr = "";
    let killed = false;
    const timer = setTimeout(() => {
      killed = true;
      child.kill();
    }, timeoutMs);
    child.stdout.on("data", (d) => {
      stdout += d.toString("utf8");
    });
    child.stderr.on("data", (d) => {
      stderr += d.toString("utf8");
    });
    child.on("error", (err) => {
      clearTimeout(timer);
      resolve({
        ok: false,
        code: -1,
        timedOut: false,
        ms: Date.now() - started,
        stdout: redactSecrets(stdout),
        stderr: redactSecrets(String(err.message)),
      });
    });
    child.on("close", (code) => {
      clearTimeout(timer);
      resolve({
        ok: !killed && code === 0,
        code,
        timedOut: killed,
        ms: Date.now() - started,
        stdout: redactSecrets(stdout),
        stderr: redactSecrets(stderr),
      });
    });
  });
}

export function jsonResult(payload) {
  return {
    content: [{ type: "text", text: JSON.stringify(payload, null, 2) }],
    isError: payload.ok === false,
  };
}
