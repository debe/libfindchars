import { markdown, pages, reply } from "../markdown.js";
export const GET = async () => reply((await Promise.all((await pages()).map(markdown))).join("\n---\n\n"));
