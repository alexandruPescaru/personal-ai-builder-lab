import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { fileURLToPath } from "node:url";
import path from "node:path";
import readline from "node:readline";

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, "../../..");
const actionScript = path.resolve(here, "..", "Invoke-LabLocalAction.ps1");
const powershell = process.env.LAB_POWERSHELL || "pwsh";
const protocolVersion = "2025-03-26";
const maxResponseChars = 18000;

const tools = [
  ["lab_git_status", "Read the local repository branch and working-tree status.", "git-status", {}, true, false],
  ["lab_git_log", "Read the latest five local Git commits.", "git-log", {}, true, false],
  ["lab_git_branch", "Read the current local Git branch.", "git-branch", {}, true, false],
  ["lab_git_diff_check", "Run git diff --check. This checks whitespace errors and does not change files.", "git-diff-check", {}, true, false],
  ["lab_git_fetch", "Fetch origin. A Windows approval dialog must be accepted locally before this action runs.", "git-fetch", {}, false, true],
  ["lab_git_pull_ff", "Fast-forward-only pull. Requires a clean working tree and a Windows approval dialog.", "git-pull-ff", {}, false, true],
  ["lab_docker_ps", "List running Docker containers. Does not expose environment variables or mounts.", "docker-ps", {}, true, false],
  ["lab_docker_container_status", "Read a container's name, state and health only; does not expose environment variables or mounts.", "docker-container-status", { containerName: "string" }, true, false],
  ["lab_azure_account", "Read the currently selected Azure CLI account and tenant. No Azure changes are made.", "azure-account", {}, true, false],
  ["lab_azure_resource_group", "Read basic metadata for one named Azure resource group. No Azure changes are made.", "azure-resource-group", { resourceGroup: "string" }, true, false],
  ["lab_file_list", "List files in a repository-relative directory. Secret paths and .local-backups are excluded.", "file-list", { relativePath: "string?" }, true, false],
  ["lab_file_read", "Read one UTF-8 repository file up to 64 KiB. Paths outside the repository and secret-like files are denied.", "file-read", { relativePath: "string" }, true, false],
  ["lab_run_local_agent_tests", "Run the local-agent validation suite (Node MCP protocol tests, PowerShell syntax validation and local smoke tests). A Windows approval dialog must be accepted locally.", "test-local-agent", {}, false, true]
];

const schemas = {
  containerName: { type: "string", minLength: 1, maxLength: 128, pattern: "^[A-Za-z0-9_.-]+$" },
  resourceGroup: { type: "string", minLength: 1, maxLength: 90, pattern: "^[A-Za-z0-9_.()\\-]+$" },
  relativePath: { type: "string", minLength: 1, maxLength: 512 }
};

function toolDefinition(entry) {
  const [name, description, , params, readOnly] = entry;
  const properties = {};
  const required = [];
  for (const [key, type] of Object.entries(params)) {
    const optional = type.endsWith("?");
    properties[key] = schemas[key];
    if (!optional) required.push(key);
  }
  return {
    name, description,
    inputSchema: { type: "object", properties, required, additionalProperties: false },
    annotations: {
      readOnlyHint: readOnly,
      destructiveHint: name === "lab_git_pull_ff" || name === "lab_run_local_agent_tests",
      idempotentHint: readOnly,
      openWorldHint: false
    },
  };
}

function send(message) {
  process.stdout.write(JSON.stringify(message) + "\n");
}

function validateArgs(entry, args) {
  const [, , , params] = entry;
  if (!args || typeof args !== "object" || Array.isArray(args)) throw new Error("Tool arguments must be an object.");
  const allowed = new Set(Object.keys(params));
  for (const key of Object.keys(args)) {
    if (!allowed.has(key)) throw new Error("Unsupported argument: " + key);
  }
  for (const [key, type] of Object.entries(params)) {
    const optional = type.endsWith("?");
    if (!optional && (typeof args[key] !== "string" || args[key].length === 0)) throw new Error("Missing or invalid " + key + ".");
    if (args[key] !== undefined && typeof args[key] !== "string") throw new Error(key + " must be a string.");
    if (args[key] && args[key].length > 512) throw new Error(key + " is too long.");
    if (key === "containerName" && args[key] && !/^[A-Za-z0-9_.-]{1,128}$/.test(args[key])) throw new Error("Invalid container name.");
    if (key === "resourceGroup" && args[key] && !/^[A-Za-z0-9_.()-]{1,90}$/.test(args[key])) throw new Error("Invalid resource group name.");
  }
}

function runPowerShell(entry, args, requestId) {
  const action = entry[2];
  const argv = [
    "-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-STA", "-File", actionScript,
    "-Action", action,
    "-RepositoryPath", repoRoot,
    "-RequestId", requestId
  ];
  if (args.relativePath !== undefined) argv.push("-RelativePath", args.relativePath);
  if (args.resourceGroup !== undefined) argv.push("-ResourceGroup", args.resourceGroup);
  if (args.containerName !== undefined) argv.push("-ContainerName", args.containerName);
  if (entry[5]) argv.push("-RequireInteractiveApproval");

  return new Promise((resolve, reject) => {
    const child = spawn(powershell, argv, {
      cwd: repoRoot,
      windowsHide: false,
      shell: false,
      env: { ...process.env, POWERSHELL_TELEMETRY_OPTOUT: "1" },
      stdio: ["ignore", "pipe", "pipe"]
    });
    let stdout = "";
    let stderr = "";
    let settled = false;
    const timeout = setTimeout(() => {
      if (settled) return;
      settled = true;
      child.kill();
      reject(new Error("Local action exceeded the MCP server timeout."));
    }, 190000);
    child.stdout.setEncoding("utf8");
    child.stderr.setEncoding("utf8");
    child.stdout.on("data", chunk => { if (stdout.length < maxResponseChars) stdout += chunk.slice(0, maxResponseChars - stdout.length); });
    child.stderr.on("data", chunk => { if (stderr.length < maxResponseChars) stderr += chunk.slice(0, maxResponseChars - stderr.length); });
    child.on("error", error => {
      if (settled) return;
      settled = true;
      clearTimeout(timeout);
      reject(error);
    });
    child.on("close", code => {
      if (settled) return;
      settled = true;
      clearTimeout(timeout);
      resolve({ code: code ?? 1, stdout: stdout.trim(), stderr: stderr.trim() });
    });
  });
}

async function handleToolCall(name, args) {
  const entry = tools.find(item => item[0] === name);
  if (!entry) throw new Error("Unknown tool.");
  validateArgs(entry, args);
  const requestId = randomUUID();
  const result = await runPowerShell(entry, args, requestId);
  const body = [
    "request_id: " + requestId,
    "action: " + entry[2],
    "exit_code: " + result.code,
    result.stdout,
    result.stderr ? "stderr:\n" + result.stderr : ""
  ].filter(Boolean).join("\n");
  return {
    content: [{ type: "text", text: body.slice(0, maxResponseChars) }],
    isError: result.code !== 0
  };
}

async function handle(message) {
  if (!message || typeof message !== "object" || typeof message.method !== "string") return;
  const id = message.id;
  const reply = (result) => send({ jsonrpc: "2.0", id, result });
  const fail = (code, text) => send({ jsonrpc: "2.0", id, error: { code, message: text } });
  try {
    switch (message.method) {
      case "initialize":
        reply({
          protocolVersion,
          capabilities: { tools: { listChanged: false } },
          serverInfo: { name: "ai-builder-lab-local-agent", version: "0.2.0" },
          instructions: "Local-only AI Builder Lab tools. Never execute arbitrary shell commands. Read-only inspection is automatic. Git fetch, fast-forward pull and test execution trigger a local Windows approval dialog. File inspection is limited to safe repository-relative paths. Azure tools are read-only. The server does not connect to PostgreSQL, Azure queues or n8n."
        });
        return;
      case "notifications/initialized":
      case "notifications/cancelled":
        return;
      case "ping":
        reply({});
        return;
      case "tools/list":
        reply({ tools: tools.map(toolDefinition) });
        return;
      case "tools/call": {
        const name = message.params?.name;
        const args = message.params?.arguments ?? {};
        const result = await handleToolCall(name, args);
        reply(result);
        return;
      }
      default:
        if (id !== undefined) fail(-32601, "Method not found: " + message.method);
    }
  } catch (error) {
    if (id !== undefined) fail(-32000, error?.message ?? "Local MCP tool failed.");
  }
}

let requestQueue = Promise.resolve();
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity, terminal: false });
rl.on("line", line => {
  if (!line.trim()) return;
  let message;
  try { message = JSON.parse(line); }
  catch { send({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Invalid JSON." } }); return; }
  requestQueue = requestQueue.then(() => handle(message)).catch(error => {
    process.stderr.write("MCP request handling failed: " + (error?.message ?? "unknown error") + "\n");
  });
});
rl.on("close", () => process.exit(0));
