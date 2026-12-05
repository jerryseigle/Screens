// Text files the build bundles into the Worker as strings.
declare module "*.html" { const text: string; export default text; }
declare module "*.css" { const text: string; export default text; }
declare module "*.txt" { const text: string; export default text; }
