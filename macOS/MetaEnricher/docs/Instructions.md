# App Review Notes (macOS)

Text for App Store Connect → App Review Information → Notes. Replace the two placeholders in the Ollama Cloud section before you submit, and revoke the key after the review. Never commit a real key.

---

MetaEnricher writes titles, descriptions, keywords and locations into the user's photo files. The descriptions are suggested by an AI model. You do NOT need to install anything to test it.

HOW TO TEST ON macOS 27 WITH APPLE INTELLIGENCE

1. Open the app, choose "MetaEnricher schema", click Browse… and select any empty folder. Click Continue.
2. "Set Up AI" shows "AI is ready" with Apple Intelligence selected. Click Continue and finish the setup.
3. Click Import and choose a folder with a few JPEG photos. They are copied into the library.
4. Select the new session on the left, then a photo. If the session has only originals, the app shows them automatically.
5. Click "Suggest with AI". The fields are filled in within a few seconds. Click Save to write them into the file.

The model is Apple's Foundation Models framework. It runs on the Mac, and photos do not leave it.

HOW TO TEST WITHOUT APPLE INTELLIGENCE (macOS 26, or if Apple Intelligence is off)

1. In the "Set Up AI" step, or in Settings, choose Ollama and open "Use a server with an API key".
2. Server URL: https://ollama.com
   API Key: <REVIEW KEY>
3. Click Connect. The app selects the model gemma4:31b.
4. Click "Suggest with AI" on a photo. The app first asks for permission to send photos to ollama.com. Click "Send Photos".

Demo key valid until: <DATE>

ABOUT THE AI OPTIONS

- Apple Intelligence: on the device, no account.
- Ollama on the user's own Mac: optional, free, installed by the user. Photos stay on the Mac.
- Ollama Cloud or the user's own server: optional. The user enters an address and an API key. Before the first photo is sent, the app names the server, lists what is sent and asks for permission. The key is stored in the Keychain.

PLACE NAMES

When AI describes a photo that has GPS data, the app sends the coordinates to OpenStreetMap to find the city and country. Settings → Place Names says so.

No account is needed for the app itself. Browsing, importing and editing metadata by hand work without AI.
