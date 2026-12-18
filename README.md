<img src="Policy%20Deferral%20Icon.png" alt="Policy Deferral" width="128">

# Jamf Policy Deferral
![platform][platform-Jamf-shield] ![language][language-zshell-shield] ![ui][ui-swiftDialog-shield]

**macOS** script for use in **Jamf** that lets users defer a Jamf policy a set number of times before it runs anyway.

---

## Overview

| Script | User Deferrals | Deferral Limit | Deadline | Launch Daemon Re-Prompt | swiftDialog Install |
|--------|----------------|----------------|----------|-------------------------|---------------------|
| [Jamf Policy Deferral.zsh](Jamf%20Policy%20Deferral.zsh) | ✅ | ✅ | ✅ | ✅ | ✅ |

---

## Table of Contents

- [What It Does](#what-it-does)
- [Where It Looks](#where-it-looks)
- [How It Works](#how-it-works)
- [Usage](#usage)
- [Notes for Developers](#notes-for-developers)

---

## What It Does

- Prompts the logged-in user with swiftDialog to run a Jamf policy now or defer it
- Tracks the deferral count and expiration in a local plist
- Loads a Launch Daemon that brings the prompt back when each deferral runs out
- Removes the Defer button once the user runs out of deferrals or the deadline passes
- Installs swiftDialog if it's missing, after checking its Team ID

---

## Where It Looks

**Deferral file:**
```
/Library/Application Support/Jamf/com.beatlemike.<Deferral Name>.plist
```

**System-level paths:**
- `/Library/LaunchDaemons/com.beatlemike.<Deferral Name>.plist`
- `/usr/local/bin/dialog`
- `/usr/local/jamf/bin/jamf`
- `/usr/libexec/PlistBuddy`

**Endpoints:**
- `https://api.github.com/repos/swiftDialog/swiftDialog/releases/latest`
- `https://ics.services.jamfcloud.com/icon/hash_<Icon Hash>`

**Log file:**
```
~/Library/Logs/ORG/Jamf Policy Deferral <date>.log
```

---

## How It Works

1. **Pre-flight**
   - Exits if no user is logged in
   - Creates the deferral file with `ActiveDeferral` and `DeferralCount` set to 0 if they're missing
   - Exits quietly if the user is still inside an active deferral
   - Installs swiftDialog from GitHub if it's missing, only if the Team ID is `PWA5E9TQ59`

2. **Deferral Check**
   - Allows a deferral unless the deadline (Parameter 7) has passed or the deferral count hits the maximum

3. **Prompt**
   - With deferrals left, shows OK and Defer buttons
   - With none left, shows only OK and runs the policy after it's clicked

4. **OK**
   - Runs the deferred Jamf trigger (Parameter 4)
   - Resets the deferral count and active deferral to 0
   - Unloads and deletes the Launch Daemon
   - Exits with the deferred policy's exit code

5. **Defer**
   - Saves the deferral expiration, the new count, and a readable date to the deferral file
   - Writes and reloads the Launch Daemon so it calls the Deferral Name trigger (Parameter 11) when the deferral runs out

---

## Usage

Intended to be deployed as a Jamf policy:

- Must be run as root
- Recurring check-in or a custom trigger, plus a second policy on the Deferral Name trigger running this same script with the same parameters
- Requires a logged-in user and swiftDialog (installed automatically if missing)

**Parameters:**

| Parameter | Variable | Description | Default |
|-----------|----------|-------------|---------|
| 4 | `deferred_trigger` | Jamf trigger to run once the user clicks OK (eg: rumgui) | `trigger` |
| 5 | `deferral_duration` | How long each deferral lasts, in seconds | `3600` |
| 6 | `deferral_maximum` | How many deferrals the user gets | `3` |
| 7 | `deferral_deadline` | Unix epoch time after which deferrals stop, can be empty ([epochconverter.com](https://www.epochconverter.com/)) | *(empty)* |
| 8 | `deferral_icon` | Jamf icon hash for the prompt icon, empty uses the default | `aa63d581…bba8950ee` |
| 9 | `deferral_title` | Prompt window title (eg: Adobe Updates Need To Be Run) | `Title` |
| 10 | `deferral_message` | Prompt message | `Message` |
| 11 | `deferral_name` | Launch Daemon name and the trigger it calls (eg: rumdeferral) | `deferral` |

---

## Notes for Developers

- The Launch Daemon runs `jamf policy` in the background with `AbandonProcessGroup` so `bootout` never kills a policy that's mid-run, which is what makes it safe to reload or remove from inside the script it launched
- The `&` in the Launch Daemon's command is written as `&amp;` since it lives in XML
- The Launch Daemon is reloaded on every deferral so its `StartInterval` timer lines up with the new `ActiveDeferral` time
- Any swiftDialog exit other than OK (0) counts as a deferral, including quitting the prompt

[platform-Jamf-shield]: https://img.shields.io/badge/platform-Jamf-blue
[language-zshell-shield]: https://img.shields.io/badge/language-zshell-green
[ui-swiftDialog-shield]: https://img.shields.io/badge/ui-swiftDialog-yellow
