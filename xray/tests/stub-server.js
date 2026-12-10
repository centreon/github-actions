// Local stand-in for the Xray and Jira APIs: answers the scripted
// [status, body] pairs of ANSWERS_FILE in order and logs every request body.
// A status of "hang" never answers, as a stalled connection.
const fs = require("node:fs");
const http = require("node:http");

const [answersFile, logFile, portFile] = process.argv.slice(2);
const answers = JSON.parse(fs.readFileSync(answersFile, "utf8"));

const server = http.createServer((request, response) => {
  let body = "";
  request.on("data", (chunk) => (body += chunk));
  request.on("end", () => {
    fs.appendFileSync(logFile, `${request.method} ${request.url} ${body}\n`);
    const [status, answer] = answers.shift() || [
      599,
      "no scripted answer left",
    ];
    if (status === "hang") return;
    response.writeHead(status, { "Content-Type": "application/json" });
    response.end(typeof answer === "string" ? answer : JSON.stringify(answer));
  });
});
server.listen(0, "127.0.0.1", () =>
  fs.writeFileSync(portFile, String(server.address().port)),
);
