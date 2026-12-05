// Builds the browser version, then the Worker with the browser version inside it, into the one file the Mac app
// uploads. The output is checked in so building Screens never needs Node.js.
import { build } from "esbuild";
import { mkdirSync } from "node:fs";

mkdirSync("build", { recursive: true });
await build({ entryPoints: ["web/app.ts"], bundle: true, format: "iife", target: "es2022", minify: true, outfile: "build/app.txt" });
await build({
  entryPoints: ["src/worker.ts"], bundle: true, format: "esm", target: "es2022", minify: true,
  external: ["cloudflare:workers"], loader: { ".html": "text", ".css": "text", ".txt": "text" },
  banner: { js: "// Screens cloud services. Built from Cloud/ in the Screens repository with npm run build. Do not edit." },
  outfile: "../Apple/Resources/Cloud/screens-cloud.js",
});
console.log("Built Apple/Resources/Cloud/screens-cloud.js");
