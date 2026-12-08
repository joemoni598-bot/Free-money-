# Phase 1 in Roblox Studio: step by step

**Goal:** open the game, press Play, and see the lobby, your own base with your name on it, and Cash that saves.

---

## Step 1: Get the place file

Download **`EscapeTheFloor.rbxlx`**. I've sent it to you in chat, and it's also in the repo at
`escape-the-floor/build/EscapeTheFloor.rbxlx`. Save it somewhere easy, such as your Desktop.

## Step 2: Open it in Studio

1. Open **Roblox Studio** and sign in.
2. Top-left: **File → Open from File…** (on the start screen it may be the **Open** button).
3. Pick `EscapeTheFloor.rbxlx` and click **Open**.
4. Open these two windows if they aren't already showing:
   - **View tab → Explorer**
   - **View tab → Output** (this is where errors show up, so keep it open)

**What you should see in Explorer:**
```
ReplicatedStorage
  └ Shared            (Config, Format, Remotes, Signal)
ServerScriptService
  └ Server
      ├ Main          (Script; starts the game)
      ├ Floors        (WaitingRoom, the placeholder floor)
      ├ Lib           (ElevatorCab)
      └ Services      (BaseService, DataService, EconomyService, ElevatorService, LobbyService,
                       PolicyGate, RemoteGuard, RunManager)
StarterPlayer
  └ StarterPlayerScripts
      └ Client
          ├ Main      (LocalScript)
          ├ Controllers (BaseController, ElevatorController, HudController)
          └ UI        (Theme)
```
The 3D view will look empty at first. **That's normal.** The lobby and bases are built by the scripts
when the game starts.

> **If the file won't open:** use "Plan B" at the bottom of this page.

## Step 3: Press Play

1. **Home tab → Play** (or press **F5**).
2. Wait about 3 seconds.

**When it works, you should see:**
- In **Output**: `[ESCAPE THE FLOOR] server ready`. A warning like
  `Studio API access is off; running without saving` is fine for now.
- You're standing **inside your own base**, which has:
  - a white marble floor with glass walls
  - **8 round display pads** with green rims
  - **2 glass-dome incubators** and an **Egg Shelf** at the back
  - a **green glowing Cash Pad** near the door, with a green beam pointing to it
  - a toast at the top: *"Welcome to ESCAPE THE FLOOR! This is your base."*
- Walk out of the door: above it is a sign with **YOUR NAME'S BASE**, and a floating
  **"YOUR BASE ▼"** marker.
- In the middle of the map is a round marble plaza with lamps, clover emblems and the brass-and-velvet
  **elevator** with its doors open. Walk in to ride it (Phase 2 tests are in TESTING.md).
- **Top-right:** your Cash (`$100`). **Bottom:** a green **HOME** button.

## Step 4: Run the Phase 1 tests

Work through the table in [TESTING.md](TESTING.md#phase-1-checklist). The main ones:

1. **Cash Pad:** wait 10 seconds, then step on the green pad. You should see *"Collected $10"*
   (your base makes $1 per second until creatures arrive) and your Cash goes up.
2. **HOME:** walk to the elevator, then tap **HOME**. You're teleported back into your base.
3. **Multiplayer:**
   - **Test tab → Clients and Servers** → set players to **3** → **Start**.
   - Three game windows open, and each player is in a **different** base with their own name on the sign
     ("Player1", "Player2", …).
   - Close one player's window. Their base sign changes back to **AVAILABLE**.
   - When you're done, click **Cleanup** on the Test tab.
4. **Phone layout:**
   - **Test tab → Device** (the phone icon) → choose **iPhone SE**.
   - Press Play. The Cash and HOME button should be fully visible and easy to tap.

## Step 5: Turn on saving (do this once)

DataStores only work in a **published** game:
1. **File → Publish to Roblox…** → **Create new game** → name it **ESCAPE THE FLOOR** → **Create**.
2. **Home tab → Game Settings → Security** → turn on **Enable Studio Access to API Services** → **Save**.
3. Press Play, collect some Cash, then **Stop**. Press Play again: your Cash is still there. ✅
4. Set the server size to 8, because there are 8 bases:
   1. Go to [create.roblox.com](https://create.roblox.com) → **Creations**.
   2. Open your game, then **Places** → your place → **Access** (or **Configure Place**).
   3. Set **Server Size = 8** and save.

## Step 6: Tell me how it went

Send me one of these:
- ✅ "Phase 1 works", and I'll start **Phase 2: the elevator**.
- ❌ Anything red in **Output**. Copy the whole red line, or send a screenshot, and I'll fix it.

---

## Plan B: building it by hand, if the place file won't open

1. **File → New → Baseplate**.
2. In **Explorer**, hover over **ReplicatedStorage** → click **+** → **Folder** → rename it `Shared`
   (click the folder, press F2).
3. Inside `Shared`, click **+** → **ModuleScript** four times. Name them `Config`, `Format`, `Remotes` and `Signal`.
   Double-click each one and replace all of its text with the matching file from `escape-the-floor/src/ReplicatedStorage/Shared/`.
4. **ServerScriptService** → **+ Folder** `Server`. Inside it:
   - **+ Script** named `Main`. Paste in `Main.server.luau`.
   - **+ Folder** `Services`, with **ModuleScripts** `BaseService`, `DataService`, `EconomyService`,
     `LobbyService`, `PolicyGate` and `RemoteGuard`. Paste each matching `.luau` file into it.
5. **StarterPlayer → StarterPlayerScripts** → **+ Folder** `Client`. Inside it:
   - **+ LocalScript** `Main`. Paste in `Main.client.luau`.
   - **+ Folder** `Controllers`, with **ModuleScripts** `BaseController` and `HudController`.
   - **+ Folder** `UI`, with the **ModuleScript** `Theme`.
6. The names must match exactly, including capitals. Then continue from Step 3.

## Common problems

| You see | Cause / fix |
|---|---|
| `Missing service BaseService` | A ModuleScript name is misspelled, or it isn't inside `Services` |
| `Infinite yield possible on 'ReplicatedStorage:WaitForChild("Remotes")'` | The server `Main` script didn't run. Check that it's a **Script** (not a LocalScript) and that it's inside ServerScriptService |
| Nothing is built, no errors | Check that `Main` is a **Script** and isn't disabled (its Enabled box should be ticked in Properties) |
| `DataStore request was rejected` | Do Step 5 (publish and enable API access) |
| You spawn on the plaza, not in your base | Wait 1–2 seconds. If you stay on the plaza, send me the Output text |
