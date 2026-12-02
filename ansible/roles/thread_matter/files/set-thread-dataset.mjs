// Hands the Thread operational dataset (hex TLVs on stdin) to the Matter server
// over its local websocket, so the network key never appears in argv or output.
const input = (await new Response(process.stdin).text()).trim();
const dataset = input.split(/\s+/).find((line) => /^[0-9a-fA-F]{32,}$/.test(line));
if (!dataset) {
  console.error("No dataset (hex TLVs) on stdin");
  process.exit(1);
}

const port = process.env.PORT || "5580";
const ws = new WebSocket(`ws://127.0.0.1:${port}/ws`);
const timer = setTimeout(() => {
  console.error("Matter server did not answer within 15 s");
  process.exit(1);
}, 15000);

ws.addEventListener("message", (event) => {
  const msg = JSON.parse(event.data);
  if (msg.schema_version !== undefined && msg.message_id === undefined) {
    ws.send(JSON.stringify({ message_id: "set-thread-dataset", command: "set_thread_dataset", args: { dataset } }));
    return;
  }
  if (msg.message_id !== "set-thread-dataset") return;
  clearTimeout(timer);
  ws.close();
  if (msg.error_code !== undefined) {
    console.error(`Matter server refused the dataset: ${msg.error_code} ${msg.details ?? ""}`);
    process.exit(1);
  }
  console.log("Thread dataset stored in the Matter server.");
});
ws.addEventListener("error", () => {
  console.error("Cannot connect to the Matter server websocket");
  process.exit(1);
});
