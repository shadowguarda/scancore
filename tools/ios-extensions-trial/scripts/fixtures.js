// The site the test extension reads: the files of the host's own tests
// (tests/fixtures/host), on this machine only.
//   node fixtures.js <port>
const http = require("http"), fs = require("fs"), path = require("path");
const root = path.join(__dirname, "..", "..", "..", "tests", "fixtures", "host");
const files = {
  "/popular": "popular.json", "/search": "search.json", "/series/1": "series-1.json", "/series/1/chapters": "chapters.json",
  "/chapter/1/pages": "pages.json", "/chapter/2/pages": "pages.json", "/page/2": "page-2.json",
};
http.createServer((request, response) => {
  const file = files[new URL(request.url, "http://fixture.test").pathname];
  console.log(request.method, request.url, file || 404);
  const send = () => {
    response.writeHead(file ? 200 : 404, { "Content-Type": "application/json" });
    response.end(file ? fs.readFileSync(path.join(root, file)) : "{}");
  };
  // Long enough to end the helper in the middle of a call.
  if (request.url.includes("slow")) setTimeout(send, 5000); else send();
}).listen(+process.argv[2], "127.0.0.1", () => console.log("ready"));
