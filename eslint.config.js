import ignores from "@vllnt/eslint-config/ignores";
import nodejs from "@vllnt/eslint-config/nodejs";

export default [
  ...ignores,
  ...nodejs,
  {
    languageOptions: {
      parserOptions: { project: "./tsconfig.lint.json", projectService: false },
    },
  },
];
