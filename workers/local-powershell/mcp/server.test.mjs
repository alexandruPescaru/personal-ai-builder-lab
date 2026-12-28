import test from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import path from "node:path";
import readline from "node:readline";

const serverPath = path.join(path.dirname(fileURLToPath(import.meta.url)), "server.mjs");

function startServer() {
  const child = spawn(process.execPath, [serverPath], { stdio: ["pipe", "pipe", "pipe"] });
  const lines = readline.createInterface({ input: child.stdout, crlfDelay: Infinity });
  const pending = [];
  const waiters = [];
  lines.on("line", line => {
    let value;
    try { value = JSON.parse(line); } catch { return; }
    const waiter = waiters.shift();
    if (waiter) waiter(value);
    else pending.push(value);
  });
  return {
    child,
    send(value) { child.stdin.write(JSON.stringify(value) + "\n"); },
    next() {
      if (pending.length) return Promise.resolve(pending.shift());
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error("Timed out waiting for MCP response.")), 3000);
        waiters.push(value => { clearTimeout(timer); resolve(value); });
      });
    },
    close() { child.kill(); lines.close(); }
  };
}

test("MCP initialize advertises local stdio server", async () => {
  const server = startServer();
  try {
    server.send({ jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-03-26", capabilities: {}, clientInfo: { name: "test", version: "1" } } });
    const response = await server.next();
    assert.equal(response.id, 1);
    assert.equal(response.result.serverInfo.name, "ai-builder-lab-local-agent");
    assert.ok(response.result.capabilities.tools);
    assert.match(response.result.instructions, /local Windows approval/i);
  } finally { server.close(); }
});

test("tool list exposes bounded actions and no general shell", async () => {
  const server = startServer();
  try {
    server.send({ jsonrpc: "2.0", id: 1, method: "tools/list", params: {} });
    const response = await server.next();
    const names = response.result.tools.map(tool => tool.name);
    assert.ok(names.includes("lab_git_status"));
    assert.ok(names.includes("lab_azure_account"));
    assert.ok(names.includes("lab_file_read"));
    assert.ok(names.includes("lab_run_local_agent_tests"));
    assert.equal(names.some(name => /shell|exec|command/i.test(name)), false);
    assert.equal(response.result.tools.find(tool => tool.name === "lab_git_fetch").annotations.readOnlyHint, false);
    assert.equal(response.result.tools.find(tool => tool.name === "lab_git_pull_ff").annotations.destructiveHint, true);
    assert.equal(response.result.tools.find(tool => tool.name === "lab_run_local_agent_tests").annotations.destructiveHint, true);
  } finally { server.close(); }
});

test("unknown tool is rejected without spawning PowerShell", async () => {
  const server = startServer();
  try {
    server.send({ jsonrpc: "2.0", id: 9, method: "tools/call", params: { name: "shell_exec", arguments: { command: "whoami" } } });
    const response = await server.next();
    assert.equal(response.id, 9);
    assert.equal(response.error.code, -32000);
    assert.match(response.error.message, /Unknown tool/);
  } finally { server.close(); }
});

test("invalid arguments are rejected before local execution", async () => {
  const server = startServer();
  try {
    server.send({ jsonrpc: "2.0", id: 10, method: "tools/call", params: { name: "lab_file_read", arguments: { relativePath: "../.git/config", extra: true } } });
    const response = await server.next();
    assert.equal(response.id, 10);
    assert.equal(response.error.code, -32000);
    assert.match(response.error.message, /Unsupported argument/);
  } finally { server.close(); }
});
