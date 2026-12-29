<img src="main-pc/files/icon.png" width="96" alt="PC Remote icon">

# PC Remote

Control a Windows PC from your phone: open apps, change the volume, use a trackpad, shut it down and wake it up again. It runs on your own PCs and is free to use.

> **Early version.** Opening apps works on a real PC. The other features have mostly been tested against a simulated one, so expect some rough edges.

<p>
  <img src="docs/remote.png" width="260" alt="PC Remote main page with launch buttons, apps and volume">
  <img src="docs/control.png" width="260" alt="PC Remote controls for the screen, sound and power">
  <img src="docs/trackpad.png" width="260" alt="PC Remote trackpad and keyboard">
</p>

## What it does

**Main PC (Windows)**

- Open one app or a group of apps with one tap
- Start Steam, Ubisoft and Epic games directly, and jump to a Discord channel
- Volume dial, mute, play/pause, and a separate volume for each app making sound
- Mute or deafen yourself on Discord without opening it. It presses Discord's own buttons
- Undo: "undo that" puts back a volume, a speaker or an app, and What's open lists apps that closed lately
- From PC: get clips, screenshots and files onto your phone. Say "send me my last clip", or pick one from the list. It only copies, only from folders you tick, and only to your main phone
- Auto quiet: music and videos turn down while someone talks on Discord, then back up
- Sound presets: "save this as gaming sound", then "gaming sound" sets every app at once
- The song that's playing, and who is in your Discord call and talking
- Game reports, and a list of what takes up space. It opens things for you and can't delete anything
- PC health: graphics card temperature, processor, memory and free storage, with a warning if something is wrong. Windows doesn't share the processor's temperature
- Trackpad and keyboard, protected by a PIN
- Lock, sleep, restart and shut down
- See what's open and close one app
- Send a link, some text, or photos and files from your phone
- See browser, Steam, Epic and Ubisoft downloads
- "Done for the night" closes your apps, then shuts down only if they all closed

**Optional server PC (always-on Ubuntu)**

- Turn the main PC on with Wake-on-LAN, then open your apps
- Type or dictate requests like "turn on my PC and open Roblox Studio"
- Remember things and look back at what you asked
- Jarvis, an optional voice on your main PC
- Optional free AI for vaguer requests, using [Groq](https://groq.com) with [OVHcloud](https://www.ovhcloud.com) as a backup
- Phone alerts through [ntfy](https://ntfy.sh), with a switch for each one

## Set up the main PC

You need Windows 10 or 11. Download this repo (**Code > Download ZIP**), extract it and open `main-pc`.

1. Run **1 - Check my PC** to see your network details. It changes nothing in Windows.
2. Run **2 - Install**.
3. Run **3 - Choose apps** to pick what your phone can open.
4. Run **4 - Connect phone** and scan the code on your home Wi-Fi.
5. Optional: run **5 - Set trackpad PIN**.

On iPhone, open the page in Safari and choose **Share > Add to Home Screen**.

## Set up the server PC (optional)

1. On the main PC, open `server-pc` and run **Prepare server files**.
2. Copy the `Server` folder to your Ubuntu PC. It now contains private keys, so don't share it.
3. In that folder, run `bash install.sh`, then scan the new code.

To use it away from home, install [Tailscale](https://tailscale.com) on the server and your phone, then use the server's Tailscale address in the link.

### Waking the PC

Waking from fully off usually needs an ethernet cable, Wake-on-LAN turned on in the BIOS and Fast Startup turned off. **2 - Install** can handle the Windows settings.

## More than one PC

With the server set up, you can switch between several PCs at the top of the page. On the extra PC, run **2 - Install**, **3 - Choose apps**, then **4 - Connect phone** and choose **2** for a one-time code. On your phone, tap **Add a PC** and enter it.

**Only add someone else's PC if they agree.** They choose which apps are allowed and set their own trackpad PIN. An icon near their clock shows that PC Remote is running, and they can use it to pause remote control or cancel a shutdown. Activity alerts only cover your first PC.

### Controlling the server PC

The server appears next to your other PCs. On an Ubuntu desktop with someone signed in, your phone can open apps, change the volume and use the trackpad. Set a PIN in `~/pc-remote/pin.txt` on the server first. Choosing apps and using the trackpad both need it. Shutting the server down is left out on purpose, because everything else runs through it.

## Teaching it

Say "when I say game time, open Siege and join VC1", or tap **Teach it**. You can also write a few things it should know about you, which are sent to Groq with vaguer requests.

Built-in commands include pause, next song, "volume 40", "google how to tie a tie" and "shut down in 30 minutes".

## Asking about things

Under **Connections** you can add your town, a Roblox game, a Minecraft server, a calendar link, a Bambu printer or Steam. Then ask "how many people are playing my game?" or "how long is left on my print?" These answers come straight from each service. Other questions go to the AI. With alerts on, you hear when the Minecraft server goes down, a print finishes or your game gets busy.

Calendar links and keys stay in the server's private settings file. The printer connection only reads its status.

## Seeing the screen

On a Windows PC, run **5 - Set trackpad PIN** and say yes to seeing the screen. Then tap **See screen**: tap to click, slide to scroll, hold to right-click or drag, and use two fingers to zoom. It has no sound, uses a lot of mobile data, and the PC shows a message when someone starts watching. Nothing is recorded.

## AI control

Off until you turn it on under **More > AI control**, and it needs screen viewing allowed on the PC. It works on your first PC, from your first phone only. It can open installed apps, find and open files, arrange windows, open Windows settings pages, make folders and notes, and type into a text box after asking you.

Every job is on a fixed list in `helper.ps1`, and none of them deletes, moves, renames or replaces files. Command windows and clean-up tools are left out, and files that could run something are shown in their folder instead of opened. It only types into a text box, and won't type over selected text. Vaguer requests go to Groq as you said them. Your lists of apps and files are matched at home and aren't sent. Apps it opens can still do whatever you do in them.

## More than one phone

On the first phone, open **More > Phones > Add a phone**, pick which PCs it can control, then scan the code with the other phone. Each phone has its own key and its own alerts, and you can remove one at any time. Extra phones can't change settings, see the calendar or your notes, or add other phones.

## Sending things to the PC

Tap **Send to PC**. A link opens in the browser, text goes on the clipboard, and files are saved in **Downloads > From phone**. Files are never opened by themselves. You can also set up a Share button shortcut on iPhone, using the steps on that screen.

## Downloads

Your first PC's downloads show on the Home tab while they run. With alerts on, you hear when one finishes, and you can have the PC shut down afterwards, with 2 minutes to cancel. Ubisoft Connect doesn't share its progress, so PC Remote watches how much it is saving. Pausing it can look like it finished.

## Playing music

Say or type "play Christmas hits". It opens a YouTube Music search, or starts playing if you add a free YouTube Data API key in Settings. Searches are sent to Google.

## Watching something

Say "watch Elf" or "watch Stranger Things season 2 episode 3" and [Stremio](https://www.stremio.com) opens at that title. You still pick a stream, because its desktop app has no link that starts playing by itself.

## Hey Siri

With the server set up, make an iPhone shortcut with these steps: **Dictate Text**, **Get Contents of URL**, **Get Dictionary Value** (`say`) and **Speak Text**. In PC Remote, **Settings > Hey Siri setup** has the address and key. Use method POST, a header named `X-Key` with your key, and a JSON body with a text field named `text` set to the dictated text.

## Voice

Tap **Talk** and say what you want. It needs a free Groq key, and your phone only allows the microphone on a secure address. On the server, run:

```bash
sudo tailscale serve --bg --https=8443 8770
```

Port 8443 keeps it from replacing another app that already uses the main address. Run `tailscale serve status` first to check that 8443 is free too.

Then open the `https://...ts.net:8443` address it shows, with `/#` and your key on the end. Recordings are sent to Groq to be turned into text.

## How Jarvis behaves

- **Manners:** he calls you "sir" now and then and varies what he says. Say "call me boss" to change it, or "be serious" to turn it off
- **Follow-ups:** "open Siege", then "make it quieter", "a bit more", "close it". If two things fit, he asks which
- **Quick, but patient:** he acts as soon as a request sounds finished, and waits longer when it doesn't, such as "remind me to..."
- **Not sure:** he offers the closest thing he can do, and keeps what he didn't know under **More > Memory** so you can teach him
- **Home line:** the newest thing worth knowing, with one button. Swipe it away
- **Routines:** if you open the same apps around the same time on 4 or more days, he offers to ask you each day. Answer "yes", "not now" or "never". The question stays until you do. This is worked out on your server from your own log, and nothing about it goes to an AI

## Showing your Discord call

This uses your own free Discord app, so your keys stay on your PC. At the PC, right-click the PC Remote icon near the clock and pick **Connect Discord**. The window lists the steps, which take about 3 minutes. Then press Authorize in Discord.

Discord calls the permission it asks for control of your Discord on this PC. PC Remote only uses it to read who is in your call. To stop it, remove the app under Discord's **User Settings > Authorized Apps** and delete `discord-keys.txt`.

## Jarvis

A voice for your main PC. Say "Jarvis, open Siege", or press **Ctrl + Alt + J** and just talk. He answers out loud. His name can go at the end too, as in "open Siege, Jarvis".

Hold **Ctrl + Alt + D** and talk to dictate. When you let go, your words are typed where your cursor is. This is worked out on the PC and sent nowhere. It needs a normal text box, so it leaves password boxes and command windows alone, and it never presses Enter.

Set him up from your phone under **More > Jarvis**. He downloads about 1.3 GB, uses about 2 GB of disk space and about 1.6 GB of memory while running, and doesn't need admin rights. To have him wait for his name, right-click the PC Remote icon near the clock and tick **Listen for "Jarvis"**. His microphone can only be turned on there, never from a phone. If he misses his name, choose **Teach Jarvis my voice** in the same menu.

Everything he hears is worked out on the PC. Only the words go to your own server, which treats them like something you typed. His parts have fixed versions and are checked before they're used.

Things to try:

- "Open Claude on the left and Gemini on the right"
- "Remind me in 20 minutes to check my print", "set a 10 minute timer"
- "Good morning" for the weather, your calendar, reminders and downloads
- "Turn Discord down", "mute Siege", "switch to my headset"
- "Clip that" presses the save keys of your clip recorder. Pick which one under **More > Jarvis**
- "What does this error mean?" sends one picture of your screen to Groq. It's off until you tick **Let Jarvis look at my screen** at the PC

### Working inside apps

Tick **Let Jarvis click for me** from the PC Remote icon near the clock, and he can also press buttons, scroll and type in the window you're using. It's off until you tick it at the PC.

- "Jarvis, click Settings", "scroll down" and "go back" work without any AI
- "Jarvis, search this site for red shoes and open the first one" is worked out one step at a time, up to 20 steps
- "Jarvis, show me where to change the theme" puts a glowing ring around the right button. "Walk me through adding a friend" does it one press at a time, and you do the pressing
- "Jarvis, tell me when this is done" or "when it says ready" watches the window until it changes. Nothing about it goes to an AI
- Say "stop" at any time, or grab the mouse. Say "no, I meant the other one" to put him right, and his name to cut him off while he talks

These rules are checked on the PC itself, so nothing the AI or a web page says can change them:

- He never presses anything about deleting, removing, clearing, buying or paying, not even if you say yes. He leaves "OK" alone when the window mentions deleting
- He asks before sending, posting, saving, closing, installing or accepting, and before typing anywhere except a search box
- He stays out of password boxes, card numbers, the address bar, terminals, the registry, password managers, and windows that mention banking or checkouts
- Buttons without a name are left alone, because he can't tell what they do

The names of the buttons and the words on the window go to Groq, and never to a backup or a shared AI address. Groq's free plan covers about 300 steps a day. Lines that look like passwords or card numbers are left out first. He goes by the names of buttons, so games and other apps that draw their own won't work, and a button with a misleading name could still fool him.

After an answer he keeps listening for about 5 seconds, so you can carry on without his name. His panel wears the same colours as your phone's theme (you can turn that off). He also speaks up when a download or 3D print finishes, or someone joins your Minecraft server. Both can be turned off under **More > Jarvis**.

## Memory

Say "remember that my maths test is on Friday", then ask "when is my maths test?" Things you asked are also kept in a log for 60 days, so "what did I open yesterday?" works. You can see, delete or turn it all off under **More > Memory**. It's kept on the server, leaves out passwords, PINs, card numbers and typed text, and only your main phone and Jarvis can use it. When a request goes to the AI, remembered things that match it are sent too.

## Your own AI keys

Open **More > AI control > Your AI keys** and paste a key from Groq, Mistral, Gemini, OpenRouter or Cerebras. PC Remote checks it, picks a free model and uses it when the one before runs out. If the key doesn't show which company it's from, it asks, so a key is never sent to the wrong one.

- Keys stay in the server's private settings file and are never shown again
- Keys are used for vaguer requests and general questions. Voice from your phone, looking at your screen and working inside apps still use Groq only
- Free plans may use what you send to improve their AI, so keep private things out of it
- Keys from companies that charge for every request are refused

## A shared AI address

Programs like [FreeLLMAPI](https://github.com/tashfeenahmed/freellmapi) join several free AIs into one address. It's tried after Groq. To set it up on the server, with Docker and its own Tailscale address:

```bash
curl -fsSL https://raw.githubusercontent.com/Stxrmoni/pc-remote/main/server-pc/free-ai.sh -o free-ai.sh && bash free-ai.sh
```

1. Open the address it shows, make an account with the setup code, and add your free keys on the **Keys** page.
2. Copy the key at the top of that page, which starts with `freellmapi-`.
3. In PC Remote, open **More > AI control > Use a shared AI address**. The address is `http://localhost:3001/v1` and the model is `auto`.

What you ask goes to whichever AI answers, and free plans may use it to improve their products. Take it away again with `bash free-ai.sh remove`.

## Updates

PC Remote checks this repo and shows a button when there's a new version. Nothing installs until you tap **Update**, unless you turn on automatic updates in Settings. Each file is checked against the published list, and the previous version comes back if the new one won't start. If you fork this, change the update address in `helper.ps1` and `server.py`.

## Security

- **Updates run code from this GitHub repo on your PCs.** Only use the Update button if you trust it.

- **Never open its ports on your router.** It is made for a home network or Tailscale.
- Every request needs a random key made on your PC. Anyone with your phone link can use the remote, so keep it private.
- The phone can only open items approved on the PC. It cannot send commands to run.
- The trackpad and keyboard can control anything on your screen, so they stay off until you set a PIN.
- Pages use plain HTTP on your home network. Tailscale encrypts the connection when you're away.
- If you turn on the AI, vaguer requests are sent to Groq or OVHcloud, along with your app, button and nickname names. A plain "open X and Y" using app names or nicknames is matched on your server and sent nowhere. Your Groq key stays in the server's private settings file.
- Alerts pass through the public ntfy.sh service and leave out app and file names.

## Remove it

Run **Uninstall** in `main-pc`. On the server:

```bash
sudo systemctl disable --now pc-remote
sudo rm /etc/systemd/system/pc-remote.service /etc/sudoers.d/pc-remote
rm -r ~/pc-remote
```

If you use the ufw firewall, also remove its rules for port 8770.

## Credits

Jarvis uses [Pocket TTS](https://github.com/kyutai-labs/pocket-tts) by Kyutai for his voice (model under CC BY 4.0), [Parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) by NVIDIA to understand speech (CC BY 4.0), [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx), [Silero VAD](https://github.com/snakers4/silero-vad) and [uv](https://github.com/astral-sh/uv). They're downloaded when you set him up and aren't part of this repo.

QR codes use [qrcode-generator](https://github.com/kazuhikoarase/qrcode-generator) by Kazuhiko Arase, under the MIT license.

## Licence

[MIT](LICENSE)
