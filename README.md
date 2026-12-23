<img src="icon/icon-1024.png" width="110" align="right" alt="">

# Handsfree Wispr

Use [Wispr Flow](https://wisprflow.ai) without touching your keyboard. Say **"Hey Wispr"**, talk, say **"over"**. It sends.

> Unofficial. Made by a Wispr Flow user, not by Wispr.

## Install

You need a Mac with macOS 14 or later, and Wispr Flow. Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/abhimanyu891998/handsfree-wispr/main/install.sh | zsh
```

Or give your coding agent the link to this page and say "install this".

It downloads the code and builds the app on your own Mac, which takes about a minute.

Then:

1. Allow the **microphone**, **speech recognition** and **accessibility** when macOS asks.
2. In Wispr Flow, open **Settings > System** and turn on **Let other apps start dictation**. Websites can use the same links, so only turn it on if you are fine with that.
3. Say "Hey Wispr".

## What you can say

| Say | What happens |
|---|---|
| "Hey Wispr" | Wispr Flow starts. If your cursor is not in a text box, it is put in one |
| "over" | Your text is pasted and Enter is pressed |
| "oh, don't send this" | Your text stays in the box and Enter is not pressed |
| "cancel that" | The text is thrown away |

There are many ways to say the third one: "leave it there for now", "I'll send it myself", "let me check it first".

It tells "over" from "the meeting is over" by the words around it and by your pauses. It can still get this wrong now and then.

## Menu bar

Click the ear in the menu bar to:

- stop listening, which turns the microphone off
- turn off the text box finder, everywhere or only in the app you are using
- keep listening for a few seconds after each message, so you can go on without "Hey Wispr" (off at first)
- open it at login

**Take care in chat apps.** "Over" sends to whichever chat is open.

## Privacy

- "Hey Wispr" and the other phrases are recognised on your Mac. No audio is saved or sent anywhere by this app.
- What you dictate goes to Wispr Flow, as it always does.
- Accessibility is used to press Enter, find the text box, and take the word "over" out of the text just before it is pasted.
- It looks at the newest entry in Wispr Flow's history on your Mac, to know when your text is ready.
- The log, `~/Library/Logs/HandsfreeWispr.log`, holds times and events. It does not hold what you dictate. If you say "hey" and it was not "Hey Wispr", it notes up to three words to help fix mistakes.

## Good to know

- English only for now, and it uses your Mac's built-in microphone.
- It has been tested on very few Macs so far. Please [open an issue](https://github.com/abhimanyu891998/handsfree-wispr/issues) if something breaks.
- A Wispr Flow update could break it, because it depends on how Wispr Flow pastes.
- To update, run the install line again. macOS will ask for the permissions again.

## Remove

```bash
~/.handsfree-wispr/install.sh --remove
```

Then turn off "Let other apps start dictation" in Wispr Flow.

## What this is, in short

Wispr Flow is great at turning speech into text, but you still hold a key to start it, click the right text box, and press Enter to send. Handsfree Wispr does those three things for you. It waits in your menu bar for "Hey Wispr", puts your cursor in the text box, and lets Wispr Flow write what you say. When you say "over", it removes that word and sends your message. If you change your mind, say "oh, don't send this" and the text stays there for you to edit. It is free, open source and works in the apps you already use.

## License

[MIT](LICENSE)
