
MetaEnricher requires a locally running Ollama instance to function.

  MetaEnricher is a photo metadata enrichment tool that uses on-device AI via Ollama — a free, open-source local LLM runtime. The app does not bundle or
  distribute any AI model. Instead, it connects to a local Ollama server that the user installs and runs independently on their own Mac.

  Setup required before using the app:

  1. Download and install Ollama from https://ollama.com/download/mac
  2. Launch Ollama (it runs as a menu bar app)
  3. Pull a vision-capable model (e.g. ollama pull qwen3-vl:8b)
  4. Open MetaEnricher — it connects to Ollama at http://localhost:11434

  This is similar to how apps like Enchanted or Mia for Ollama work — they are front-end clients for a user-managed local Ollama server and do not include
   or host any AI model themselves.

  The app cannot function without Ollama installed. This is by design — all AI inference happens locally on the user's machine, ensuring full privacy and
  no cloud dependency. The app includes an in-app setup guide that walks the user through Ollama installation and model download.

  Demo account / credentials: Not applicable. No login or account is required. The reviewer needs to install Ollama (free, ~5 min) to test the app's AI features. Photo library browsing and metadata viewing work without Ollama.
