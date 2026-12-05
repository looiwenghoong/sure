# Telegram assistant (preview)

Users can chat with the Sure AI assistant from Telegram instead of opening the app.
Each Telegram account is linked to one Sure user, and questions run through the
same assistant, LLM provider and family/account permissions as the in-app chat.

## Requirements

- A working AI assistant (see [ai.md](ai.md)). The bot answers only when the
  user has AI enabled and the family's assistant is not `mcp_only`.
- A public HTTPS URL for Sure. Telegram delivers messages by webhook, so an
  instance behind NAT needs a tunnel or reverse proxy.
- Sidekiq running: questions and answers are handled in background jobs.

## Setup

1. In Telegram, talk to [@BotFather](https://t.me/BotFather), send `/newbot` and
   copy the token.
2. Set these environment variables and restart Sure:

   ```bash
   TELEGRAM_BOT_TOKEN=123456:ABC...
   TELEGRAM_BOT_USERNAME=your_sure_bot   # without the @
   TELEGRAM_WEBHOOK_SECRET=$(openssl rand -hex 32)
   APP_URL=https://sure.example.com
   ```

3. Register the webhook and the bot's command menu once:

   ```bash
   bin/rails telegram:setup
   # or: bin/rails telegram:setup URL=https://sure.example.com
   ```

   Run it again whenever the URL or the secret changes.

## Linking an account

Linking starts in Telegram, so users don't need to visit the dashboard first:

1. The user opens the bot and taps **Start**. An unlinked account gets a
   **Connect Sure account** button.
2. Tapping it opens Sure as a Telegram Mini App, inside Telegram. Telegram
   passes the app
   [signed user data](https://core.telegram.org/bots/webapps#validating-data-received-via-the-mini-app),
   and Sure checks the signature, so the request proves which Telegram
   account opened it. No BotFather setup is needed.
3. If the user isn't signed in, Sure asks them to sign in. Telegram's in-app
   browser doesn't share cookies with the user's normal browser, so this
   sign-in happens inside Telegram. Passkeys and some SSO providers may not
   work there; a password (with MFA) does. Once signed in, Sure links the
   account straight away, closes the Mini App, and the bot confirms in the chat.
4. If the user was already signed in inside Telegram, Sure instead shows the
   Telegram account and the Sure account being linked, and tapping **Connect**
   links them and closes the Mini App.

The button in the chat never expires. Telegram signs the data when the Mini
App opens, and Sure accepts that signature for 15 minutes. That's enough time
to confirm, and leaked login data can't be replayed later. Because Telegram
identifies whoever taps the button, a button forwarded to someone else links
their Telegram account, not the sender's. No token is stored.

**Settings → Telegram** (preview-gated) shows the linked account and links to
the bot. Using the assistant from Telegram also requires preview features to
be on; the bot says so if they're off.

Bot commands:

| Command | Effect |
| --- | --- |
| `/new` | Start a fresh conversation (`/new <question>` asks right away) |
| `/help` | Show usage |
| `/disconnect` | Unlink the Telegram account |

Users can also disconnect from Settings → Telegram.

## Behavior and limits

- **Limited write tools.** Telegram chats only get the tools in
  `Assistant::TELEGRAM_FUNCTION_CLASSES`: everything that reads, plus recording
  transactions and transfers and editing a transaction's name, notes, category,
  merchant and tags, and creating new categories. So "spent 12 on chicken rice
  with MariBank", "moved 500 from Bank A to Bank B" or "move Giant to a new
  Groceries category" works, and the bot confirms what it recorded. Deleting
  transactions, renaming or deleting categories, and changing accounts,
  balances, budgets, rules or
  other settings stay in the web app, because a lost phone is a weaker
  credential than a signed-in browser session. Only accounts the user can
  write to are usable. This applies to the builtin assistant. An
  [external assistant](ai.md#external-ai-assistant) uses whatever tools its own
  MCP connection grants.
- **Private chats only.** Messages from groups and channels are ignored.
- **Fresh context.** The Telegram chat feels like one conversation, but
  after 6 hours without messages (`TELEGRAM_CHAT_IDLE_HOURS`), or once a
  chat reaches 40 messages, the next message starts a new Sure chat. That
  keeps each request small and stops "change that one" from reaching an old
  transaction. `/new` starts over on demand. Earlier chats stay in the web
  app's chat list.
- **One question at a time.** While an answer is pending, new questions get a
  "still working" reply instead of queueing more LLM calls.
- **Photos.** Send a receipt or a screenshot of bank transactions (as a photo,
  or as a JPEG, PNG or WebP file under 3.5 MB), with an optional caption, and
  the assistant records what it shows. A receipt becomes one expense for its
  total. Transactions already recorded are skipped. The model must accept image
  input. Only the latest photo is sent to the model; earlier ones stay in the
  conversation as "[Photo]". Send one photo at a time, because extra photos in
  an album get the "still working" reply. Voice notes and other files aren't
  processed.
- **Photos aren't stored.** Sure keeps only Telegram's file ID. When answering,
  it downloads the image into memory, sends it to the AI provider and discards
  it. Image data is removed from Langfuse traces. The image stays on Telegram's
  servers and with your AI provider under their own retention policies.
- **Privacy.** Telegram bot chats aren't end-to-end encrypted, so questions and
  answers pass through Telegram's servers.
- Telegram conversations also appear in the in-app chat list.

## Troubleshooting

- Delivery failures are recorded as debug log entries with provider key
  `telegram` (sources `telegram.update` and `telegram.reply`).
- If the bot says connecting isn't available, Telegram rejected the button,
  usually because Sure's URL isn't HTTPS. The debug log entry has the reason.
- Telegram Web (in a browser) opens Mini Apps in a frame, which Sure's
  `frame-ancestors` policy blocks. Use the mobile or desktop app to connect.
- If the bot never answers, check `getWebhookInfo` for the webhook URL and the
  last error: `curl https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN/getWebhookInfo`.
  A `401` there means `TELEGRAM_WEBHOOK_SECRET` changed since
  `telegram:setup` last ran.
