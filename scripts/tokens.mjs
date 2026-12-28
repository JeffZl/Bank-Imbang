// Generates the CSS and Dart themes from design/tokens.json.
// `pnpm tokens` writes the files. The token test calls render() to detect stale output.
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const NOTE = "Generated from design/tokens.json by `pnpm tokens`. Do not edit.";

export const tokens = JSON.parse(readFileSync(join(root, "design/tokens.json"), "utf8"));

const kebab = (name) => name.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`);

function css() {
  const vars = (mode, indent) =>
    Object.entries(tokens.color[mode])
      .map(([name, hex]) => `${indent}--bi-${kebab(name)}: ${hex.toLowerCase()};`)
      .join("\n");
  const sizes = Object.entries(tokens.type.staff)
    .map(([name, px]) => `  --bi-type-${name}: ${px / 16}rem;`)
    .join("\n");
  return `/* ${NOTE} */
:root {
  color-scheme: light;
${vars("light", "  ")}
${sizes}
  --bi-radius: ${tokens.radius.staff}px;
  --bi-touch: ${tokens.touchTarget}px;
  --bi-motion-fast: ${tokens.motionMs.fast}ms;
  --bi-motion-normal: ${tokens.motionMs.normal}ms;
}

/* Only on screens. Paper is always light. */
@media screen {
  :root[data-theme="dark"] {
    color-scheme: dark;
${vars("dark", "    ")}
  }
}

@media screen and (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) {
    color-scheme: dark;
${vars("dark", "    ")}
  }
}
`;
}

function dart() {
  const names = Object.keys(tokens.color.light);
  const colors = (mode) =>
    names
      .map((n) => `    ${n}: Color(0xFF${tokens.color[mode][n].slice(1).toUpperCase()}),`)
      .join("\n");
  const type = Object.entries(tokens.type.customer)
    .map(([n, px]) => `  static const double ${n} = ${px};`)
    .join("\n");
  return `// ${NOTE}
import 'package:flutter/widgets.dart';

class BankColors {
  const BankColors({
${names.map((n) => `    required this.${n},`).join("\n")}
  });

${names.map((n) => `  final Color ${n};`).join("\n")}

  static const light = BankColors(
${colors("light")}
  );

  static const dark = BankColors(
${colors("dark")}
  );
}

abstract final class BankType {
  static const String family = '${tokens.font.sans}';
  static const String chineseFamily = '${tokens.font.chinese}';
${type}
}

abstract final class BankSize {
  static const double radius = ${tokens.radius.customer};
  static const double step = ${tokens.spaceStep};
  static const double touchTarget = ${tokens.touchTarget};
  static const double tablet = ${tokens.breakpoint.tablet};
  static const double desktop = ${tokens.breakpoint.desktop};
  static const double contentMaxWidth = ${tokens.contentMaxWidth.customer};
}

abstract final class BankMotion {
  static const fast = Duration(milliseconds: ${tokens.motionMs.fast});
  static const normal = Duration(milliseconds: ${tokens.motionMs.normal});
}
`;
}

/** Output path (relative to the repository) to file content. */
export function render() {
  return {
    "apps/staff/app/tokens.css": css(),
    "apps/mobile/lib/theme/tokens.g.dart": dart(),
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  for (const [path, content] of Object.entries(render())) {
    const target = join(root, path);
    mkdirSync(dirname(target), { recursive: true });
    writeFileSync(target, content);
    console.log(`wrote ${path}`);
  }
}
