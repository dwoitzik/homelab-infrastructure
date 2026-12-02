// Sends one command ({"command": ..., "args": {...}} on stdin, so codes and keys
// stay out of argv) to the Matter server's local websocket and prints the
// result as JSON. Without stdin input it prints server_info.
const input = (await new Response(process.stdin).text()).trim();
const request = input ? JSON.parse(input) : null;
const timeoutMs = Number(process.env.MATTER_TIMEOUT_S || 30) * 1000;
const port = process.env.PORT || "5580";

const ws = new WebSocket(`ws://127.0.0.1:${port}/ws`);
const timer = setTimeout(() => {
  console.error(`No answer within ${timeoutMs / 1000} s`);
  process.exit(1);
}, timeoutMs);

const finish = (code, out) => {
  clearTimeout(timer);
  if (out !== undefined) console.log(JSON.stringify(out, null, 2));
  ws.close();
  process.exit(code);
};

ws.addEventListener("message", (event) => {
  const msg = JSON.parse(event.data);
  if (msg.schema_version !== undefined && msg.message_id === undefined) {
    if (!request) finish(0, msg);
    ws.send(JSON.stringify({ message_id: "cli", command: request.command, args: request.args ?? {} }));
    return;
  }
  if (msg.message_id !== "cli") return;
  if (msg.error_code !== undefined) {
    console.error(`Error ${msg.error_code}: ${msg.details ?? ""}`);
    finish(1);
  }
  finish(0, msg.result);
});
ws.addEventListener("error", () => {
  console.error("Cannot connect to the Matter server websocket");
  process.exit(1);
});
