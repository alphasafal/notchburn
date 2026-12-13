import { generateSystemPrompt } from "@openuidev/lang-core";
import {readFileSync,writeFileSync} from "node:fs";
const library=JSON.parse(readFileSync(0,"utf8"));
const text=generateSystemPrompt({library,promptOptions:{tools:library.tools??[]}});
writeFileSync("Sources/Notchburn/Stream/Prompt.swift","// Generated from Catalog.library by Scripts/prompt.mjs\nenum GeneratedPrompt { static let text = ####\"\"\"\n"+text+"\n\"\"\"#### }\n");
