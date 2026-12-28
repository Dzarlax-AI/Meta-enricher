# App Review Notes (macOS)

Text for App Store Connect → App Review Information → Notes. There is no demo key: the review relies on Apple Intelligence. If Apple asks for a way to test the server option, answer in App Store Connect and never commit a key.

---

MetaEnricher writes titles, descriptions, keywords and locations into the user's photo files. The descriptions are suggested by an AI model. You do NOT need to install anything to test it.

Please test on macOS 27, on a Mac with Apple silicon and with Apple Intelligence turned on in System Settings. The AI then runs on the Mac: no account, key or download is needed.

HOW TO TEST

1. Open the app, choose "MetaEnricher schema", click Browse… and select any empty folder. Click Continue.
2. "Set Up AI" shows "AI is ready" with Apple Intelligence selected. Click Continue and finish the setup.
3. Click Import and choose a folder with a few JPEG photos. They are copied into the library.
4. Select the new session on the left, then a photo. If the session has only originals, the app shows them automatically.
5. Click "Suggest with AI". The fields are filled in, usually in less than a minute. Click Save to write them into the file.

The model is Apple's Foundation Models framework. It runs on the Mac, and photos do not leave it.

WITHOUT APPLE INTELLIGENCE (macOS 26, or if it is turned off)

Browsing, importing, rating and editing metadata by hand work as usual: click Continue in the "Set Up AI" step, type into the fields of a photo and click Save. AI suggestions then need Ollama, a free third-party app that the user installs, or the user's own server.

ABOUT THE AI OPTIONS

- Apple Intelligence: on the device, no account.
- Ollama on the user's own Mac: optional, free, installed by the user. Photos stay on the Mac.
- Ollama Cloud or the user's own server: optional. The user enters an address and an API key. Before the first photo is sent, the app names the server, lists what is sent and asks for permission. The key is stored in the Keychain.

PLACE NAMES

When AI describes a photo that has GPS data, the app sends the coordinates to OpenStreetMap to find the city and country. Settings → Place Names says so.

No account is needed for the app itself. Browsing, importing and editing metadata by hand work without AI.
