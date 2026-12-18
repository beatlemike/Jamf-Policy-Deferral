#!/bin/zsh --no-rcs

####################################################################################################
#
# Jamf Policy Deferral
#
####################################################################################################
#
# Description
#
#   Prompts the logged in user with swiftDialog to run a Jamf policy now or defer it. Each
#   deferral loads a Launch Daemon that re-runs this policy until the user clicks OK, runs out
#   of deferrals, or the deadline passes.
#
####################################################################################################
#
# HISTORY
#
#   Version 1.0.0, 12.17.2026, Mike Fredette (@beatlemike)
#
####################################################################################################

####################################################################################################
#
# Global Variables
#
####################################################################################################

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Jamf Parameters
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

deferred_trigger="${4:-"trigger"}"      # Parameter 4: Jamf trigger to run (eg: rumgui)
deferral_duration="${5:-"3600"}"        # Parameter 5: Seconds each deferral lasts (eg: 3600)
deferral_maximum="${6:-"3"}"            # Parameter 6: Deferrals allowed (eg: 3)
deferral_deadline="${7:-""}"            # Parameter 7: Unix epoch deadline, can be empty (eg: 1767225600)
deferral_icon="${8:-""}"                # Parameter 8: Jamf icon hash, empty uses the default icon
deferral_title="${9:-"Title"}"          # Parameter 9: Window title (eg: Adobe Updates Need To Be Run)
deferral_message="${10:-"Message"}"     # Parameter 10: Prompt message
deferral_name="${11:-"deferral"}"       # Parameter 11: Launch Daemon name and its trigger (eg: rumdeferral)

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Paths
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Binaries
dialog_bin="/usr/local/bin/dialog"
plist_buddy="/usr/libexec/PlistBuddy"
jamf_bin="/usr/local/jamf/bin/jamf"

# Launch Daemon label and path
daemon_label="com.beatlemike.$deferral_name"
daemon_plist="/Library/LaunchDaemons/$daemon_label.plist"

# Where the deferral count and dates are kept
deferral_plist="/Library/Application Support/Jamf/$daemon_label.plist"

# Icon from Jamf's icon service, falls back to the default hash
icon_url="https://ics.services.jamfcloud.com/icon/hash_${deferral_icon:-aa63d5813d6ed4846b623ed82acdd1562779bf3716f2d432a8ee533bba8950ee}"

# Where to grab swiftDialog and who should have signed it
dialog_api="https://api.github.com/repos/swiftDialog/swiftDialog/releases/latest"
dialog_team_id="PWA5E9TQ59"

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# User
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Get the logged in user and their home folder
logged_in_user=$(/usr/bin/stat -f %Su /dev/console)
user_home=$(/usr/bin/dscl . -read "/Users/$logged_in_user" NFSHomeDirectory | /usr/bin/awk '{print $2}')

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Logging
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Use the user's Logs folder if someone's logged in, otherwise the system Logs folder
if [[ -z "$logged_in_user" || "$logged_in_user" == "root" || "$logged_in_user" == "loginwindow" ]]; then
	log_dir="/Library/Logs/ORG"
else
	log_dir="$user_home/Library/Logs/ORG"
fi
log_name="Jamf Policy Deferral $(/bin/date "+%Y-%m-%d %H.%M.%S").log"
logfile="$log_dir/$log_name"

####################################################################################################
#
# Functions
#
####################################################################################################

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Logging
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Logs a timestamped message to terminal
logMe() {
	local msg="$1"
	local notimestamp="$2"

	if [[ -z "$msg" || -n "$notimestamp" ]]; then
		echo "$msg"
		[[ -n "$logfile" ]] && echo "$msg" >> "$logfile"
		return
	fi

	local ts
	ts=$(date "+%b %e %T")

	echo "$ts $msg"
	[[ -n "$logfile" ]] && echo "$ts $msg" >> "$logfile"
}

# Logs a success message
logSuccess() {
	logMe "✅ $1"
}

# Logs a warning message
logWarn() {
	logMe "⚠️ $1"
}

# Logs an error message
logError() {
	logMe "❌ $1"
}

# Logs the closing banner and exits with the given code
exitScript() {
	logMe ""
	logMe "================================================================" "banner"
	if [[ "$1" -eq 0 ]]; then
		logMe " ✅ Jamf Policy Deferral Complete" "banner"
	else
		logMe " ❌ Jamf Policy Deferral Failed ($1)" "banner"
	fi
	logMe "================================================================" "banner"

	exit "$1"
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# swiftDialog
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Installs swiftDialog if it's missing and the Team ID checks out
dialogCheck() {
	# Already installed, nothing to do
	if [[ -x "$dialog_bin" ]]; then
		logSuccess "swiftDialog found"
		return
	fi

	logWarn "swiftDialog not found, installing"

	# Grab the latest pkg URL from GitHub
	local pkg_url=$(/usr/bin/curl --silent --fail "$dialog_api" | /usr/bin/awk -F '"' '/browser_download_url/ && /pkg"/ { print $4; exit }')

	# Download it to a temp folder
	local temp_dir=$(/usr/bin/mktemp -d "/private/tmp/swiftDialog.XXXXXX")
	/usr/bin/curl --location --silent "$pkg_url" -o "$temp_dir/Dialog.pkg"

	# See who signed it
	local team_id=$(/usr/sbin/spctl -a -vv -t install "$temp_dir/Dialog.pkg" 2>&1 | /usr/bin/awk '/origin=/ {print $NF}' | /usr/bin/tr -d '()')

	# Only install it if it's really from swiftDialog
	if [[ "$team_id" == "$dialog_team_id" ]]; then
		/usr/sbin/installer -pkg "$temp_dir/Dialog.pkg" -target / > /dev/null
	else
		logError "swiftDialog Team ID didn't match ($team_id)"
	fi

	# Clean up the download
	/bin/rm -rf "$temp_dir"

	# Make sure it actually landed
	if [[ -x "$dialog_bin" ]]; then
		logSuccess "swiftDialog installed"
	else
		logError "swiftDialog install failed"
		exitScript 1
	fi
}

# Shows the prompt with OK and Defer buttons
promptWithDeferral() {
	"$dialog_bin" \
		--title "$deferral_title" \
		--message "$deferral_message" \
		--icon "$icon_url" \
		--button2text "Defer"
}

# Shows the prompt with only an OK button
promptNoDeferral() {
	"$dialog_bin" \
		--title "$deferral_title" \
		--message "$deferral_message" \
		--icon "$icon_url"
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Deferral Config
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Creates the deferral plist and its keys if they're missing
verifyConfigFile() {
	# Make sure the folder exists
	/bin/mkdir -p "$(/usr/bin/dirname "$deferral_plist")"

	# Add each key at 0 if it isn't there yet
	for key in ActiveDeferral DeferralCount; do
		if ! $plist_buddy -c "Print :$key" "$deferral_plist" > /dev/null 2>&1; then
			$plist_buddy -c "Add :$key integer 0" "$deferral_plist" > /dev/null 2>&1
		fi
	done

	# Bail if we still can't read it
	if ! $plist_buddy -c "Print :DeferralCount" "$deferral_plist" > /dev/null 2>&1; then
		logError "Cannot write to the deferral file: $deferral_plist"
		exitScript 1
	fi

	logSuccess "Deferral file ready: $deferral_plist"
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Launch Daemon
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Writes the Launch Daemon and reloads it so its timer starts now
createLaunchDaemon() {
	# Unload the old one so the timer resets
	/bin/launchctl bootout "system/$daemon_label" > /dev/null 2>&1
	/bin/sleep 1

	# Write the Launch Daemon
/bin/cat > "$daemon_plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$daemon_label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/zsh</string>
    <string>-c</string>
    <string>$jamf_bin policy -trigger $deferral_name &amp;</string>
  </array>
  <key>AbandonProcessGroup</key>
  <true/>
  <key>StartInterval</key>
  <integer>$deferral_duration</integer>
</dict>
</plist>
EOF

	# Set the permissions launchd wants
	/usr/sbin/chown root:wheel "$daemon_plist"
	/bin/chmod 644 "$daemon_plist"

	# Load it up
	if /bin/launchctl bootstrap system "$daemon_plist"; then
		logSuccess "Launch Daemon loaded: $daemon_label"
	else
		logWarn "Launch Daemon didn't load, recurring check-in will have to catch it"
	fi
}

# Unloads and deletes the Launch Daemon
removeLaunchDaemon() {
	/bin/launchctl bootout "system/$daemon_label" > /dev/null 2>&1
	/bin/rm -f "$daemon_plist"
	logSuccess "Launch Daemon removed"
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Actions
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Runs the deferred policy, resets the deferral, and removes the Launch Daemon
runPolicy() {
	logMe "Running Jamf trigger: $deferred_trigger"

	# Do the thing and hang on to how it went
	$jamf_bin policy -trigger "$deferred_trigger"
	policy_exit=$?

	# Back to square one
	$plist_buddy -c "Set :ActiveDeferral 0" "$deferral_plist"
	$plist_buddy -c "Set :DeferralCount 0" "$deferral_plist"
	$plist_buddy -c "Delete :HumanReadableDeferralDate" "$deferral_plist" > /dev/null 2>&1
	logSuccess "Deferral count reset"

	# No more nagging
	removeLaunchDaemon

	if [[ $policy_exit -eq 0 ]]; then
		logSuccess "Policy ran"
	else
		logError "Policy failed ($policy_exit)"
	fi
}

# Saves the next deferral and reloads the Launch Daemon
deferPolicy() {
	# Work out when this deferral runs out
	local deferral_until=$(( $(/bin/date +%s) + deferral_duration ))
	local deferral_readable=$(/bin/date -r $deferral_until)
	deferral_count=$(( deferral_count + 1 ))

	# Write it all down
	$plist_buddy -c "Set :ActiveDeferral $deferral_until" "$deferral_plist"
	$plist_buddy -c "Set :DeferralCount $deferral_count" "$deferral_plist"
	$plist_buddy -c "Delete :HumanReadableDeferralDate" "$deferral_plist" > /dev/null 2>&1
	$plist_buddy -c "Add :HumanReadableDeferralDate string $deferral_readable" "$deferral_plist"

	# Set the timer to come back
	createLaunchDaemon

	logSuccess "User chose deferral $deferral_count of $deferral_maximum, back at $deferral_readable"
}

####################################################################################################
#
# Do The Thing
#
####################################################################################################

/bin/mkdir -p "$log_dir"
[[ "$log_dir" == "$user_home"* ]] && /usr/sbin/chown -R "$logged_in_user" "$log_dir"
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Begin Log
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "================================================================" "banner"
logMe " Jamf Policy Deferral" "banner"
logMe "================================================================" "banner"
logMe ""

# Make sure someone is actually logged in to see the prompt
if [[ -z "$logged_in_user" || "$logged_in_user" == "root" || "$logged_in_user" == "loginwindow" ]]; then
	logError "No user logged in"
	exitScript 1
fi

logSuccess "Logged in user: $logged_in_user"
logSuccess "User home: $user_home"
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Pre-flight
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Pre-flight" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

verifyConfigFile

# Get the current time in unix epoch seconds
current_time=$(/bin/date +%s)

# Bail quietly if the user is still inside a deferral
active_deferral=$($plist_buddy -c "Print :ActiveDeferral" "$deferral_plist")
if [[ $current_time -lt $active_deferral ]]; then
	logSuccess "Active deferral until $(/bin/date -r $active_deferral), exiting"
	exitScript 0
fi
logSuccess "No active deferral"

dialogCheck
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Deferral Check
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Deferral Check" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

# Get the current deferral count
deferral_count=$($plist_buddy -c "Print :DeferralCount" "$deferral_plist")
logMe "Deferrals used: $deferral_count of $deferral_maximum"

# Past the deadline or out of deferrals means no more Defer button
if [[ -n "$deferral_deadline" && $deferral_deadline -lt $current_time ]]; then
	logWarn "Deadline passed, no deferrals allowed"
	allow_deferral="false"
elif [[ $deferral_count -ge $deferral_maximum ]]; then
	logWarn "Out of deferrals"
	allow_deferral="false"
else
	logSuccess "Deferral allowed"
	allow_deferral="true"
fi
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Prompt
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Prompt" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

if [[ "$allow_deferral" == "true" ]]; then
	# OK runs the policy, anything else is a deferral
	if promptWithDeferral; then
		logSuccess "User clicked OK"
		runPolicy
	else
		deferPolicy
		exitScript 0
	fi
else
	# No choice this time, the policy runs after they click OK
	promptNoDeferral
	runPolicy
fi

####################################################################################################
#
# Exit
#
####################################################################################################

exitScript $policy_exit
