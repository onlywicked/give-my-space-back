extension AdminHelper {
    /// The helper, installed root:wheel at `installedPath` and allowed without a password for one account by a sudoers
    /// file. Any program that account runs can call it, so every command checks its own arguments and the account comes
    /// from `SUDO_USER`, never from an argument. Run by a normal account, as the tests do, it works on the folders
    /// `GMSB_ADMIN_ROOT` and `GMSB_ADMIN_HOME` name and only prints the commands that would change the Mac.
    public static let script = #"""
        #!/bin/bash
        # GiveMySpaceBack's admin helper: a fixed set of commands, each checking its own arguments.
        set -u
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        umask 022
        self=/Library/PrivilegedHelperTools/space.boyfrom.givemyspaceback.admin

        if [ "$(/usr/bin/id -u)" = 0 ]; then
          root=""
          dry=""
          user="${SUDO_USER:-}"
          case "$user" in "" | root | *[!A-Za-z0-9._-]*) echo "no invoking account" >&2; exit 1 ;; esac
          uid="$(/usr/bin/id -u "$user" 2>/dev/null)" || { echo "unknown account" >&2; exit 1; }
          gid="$(/usr/bin/id -g "$user" 2>/dev/null)" || exit 1
          home="$(/usr/bin/dscl . -read "/Users/$user" NFSHomeDirectory 2>/dev/null | /usr/bin/sed -n 's/^NFSHomeDirectory: //p')"
        else
          root="${GMSB_ADMIN_ROOT:?}"
          dry=1
          user="$(/usr/bin/id -un)"
          uid="$(/usr/bin/id -u)"
          gid="$(/usr/bin/id -g)"
          home="${GMSB_ADMIN_HOME:?}"
        fi
        [ "$uid" != 0 ] || { echo "not for the root account" >&2; exit 1; }
        case "$home" in /?*) ;; *) echo "no home folder" >&2; exit 1 ;; esac

        # Runs a command that changes the Mac, or, for the tests, prints it.
        change() {
          if [ -n "$dry" ]; then echo "RUN $*"; else "$@"; fi
        }

        # Sets FULL and REL (FULL below the system root) when $1 is a plain absolute path there with no link on the way.
        plain() {
          local path="$1" current part
          local -a parts
          case "$path" in *$'\n'* | *//* | */./* | */../* | */. | */.. | */) return 1 ;; esac
          case "$path" in /var/* | /tmp/* | /etc/*) path="/private$path" ;; esac
          case "$path" in "$root"/?*) ;; *) return 1 ;; esac
          FULL="$path"
          REL="${path#"$root"/}"
          IFS=/ read -r -a parts <<< "$REL"
          current="$root"
          for part in "${parts[@]}"; do
            current="$current/$part"
            [ -L "$current" ] && return 1
          done
          return 0
        }

        # How REL may go: "any" (deleted or moved to the Trash) for logs, caches and installers macOS makes again, "trash"
        # for what an app left for everyone and for the app itself. Nothing else.
        kind() {
          local name="${REL##*/}" folder="${REL%/*}" id
          case "$REL" in
            private/var/log/?* | private/var/db/diagnostics/?* | Library/Logs/?* | Library/Caches/?*) echo any; return 0 ;;
            "Library/Application Support/GarageBand" | "Library/Application Support/Logic" | "Library/Audio/Apple Loops") echo any; return 0 ;;
          esac
          case "$REL" in "Applications/Install macOS "*.app) [ "$folder" = Applications ] && { echo any; return 0; } ;; esac
          case "$name" in [Cc][Oo][Mm].[Aa][Pp][Pp][Ll][Ee].* | space.boyfrom.givemyspaceback.admin) return 1 ;; esac
          [ "$folder" = "$REL" ] && return 1
          case "$folder" in
            Library/LaunchDaemons | Library/LaunchAgents | Library/PrivilegedHelperTools | "Library/Application Support" | \
              Library/Caches | Library/Preferences | Library/Logs | Library/Audio/Plug-Ins/Components | \
              Library/Audio/Plug-Ins/VST | Library/Audio/Plug-Ins/VST3 | Library/Audio/Plug-Ins/HAL | Library/PreferencePanes | \
              "Library/Input Methods" | "Library/Screen Savers" | "Library/Internet Plug-Ins" | Library/QuickLook | \
              Library/ColorPickers | Library/Automator | Library/Dictionaries | Library/Services | Library/Spotlight | \
              "Library/Contextual Menu Items")
              echo trash; return 0 ;;
            private/var/db/receipts)
              case "$name" in *.plist | *.bom) echo trash; return 0 ;; esac
              return 1 ;;
          esac
          case "$name" in *.app) ;; *) return 1 ;; esac
          case "$folder" in
            Applications | Applications/* | Volumes/*/Applications | Volumes/*/Applications/*) ;;
            *) return 1 ;;
          esac
          case "${folder#*Applications}" in */*/* | *.app | *.app/*) return 1 ;; esac
          id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$FULL/Contents/Info.plist" 2>/dev/null)"
          case "$id" in [Cc][Oo][Mm].[Aa][Pp][Pp][Ll][Ee].*) return 1 ;; esac
          echo trash
        }

        # remove ID trash|delete DEVICE:INODE PATH: stops a launch job first, then deletes the item or moves it to the
        # account's Trash and gives it back to the account. Prints OK ID [WHERE], CHANGED ID, REFUSED ID or FAIL ID.
        remove() {
          local id="$1" mode="$2" identity="$3" how trash name dest n=2
          case "$id" in "" | *[!A-Za-z0-9_-]*) echo "FAIL -"; return ;; esac
          case "$mode" in trash | delete) ;; *) echo "REFUSED $id"; return ;; esac
          case "$identity" in *[!0-9:]* | "") echo "REFUSED $id"; return ;; esac
          plain "$4" || { echo "REFUSED $id"; return; }
          how="$(kind)" || { echo "REFUSED $id"; return; }
          [ "$mode" = trash ] || [ "$how" = any ] || { echo "REFUSED $id"; return; }
          if [ ! -e "$FULL" ] || [ -L "$FULL" ] || [ "$(/usr/bin/stat -f '%d:%i' "$FULL")" != "$identity" ]; then
            echo "CHANGED $id"
            return
          fi
          case "${REL%/*}" in
            Library/LaunchDaemons) change /bin/launchctl bootout system "$FULL" 2>/dev/null ;;
            Library/LaunchAgents) change /bin/launchctl bootout "gui/$uid" "$FULL" 2>/dev/null ;;
          esac
          if [ "$mode" = delete ]; then
            /bin/rm -rf -- "$FULL" && echo "OK $id" || echo "FAIL $id"
            return
          fi
          trash="$home/.Trash"
          [ -L "$trash" ] && { echo "FAIL $id"; return; }
          if [ ! -d "$trash" ]; then
            /bin/mkdir -p "$trash" && /usr/sbin/chown "$uid:$gid" "$trash" || { echo "FAIL $id"; return; }
          fi
          name="${FULL##*/}"
          dest="$trash/$name"
          while [ -e "$dest" ] || [ -L "$dest" ]; do
            dest="$trash/$n $name"
            n=$((n + 1))
          done
          if /bin/mv -n "$FULL" "$dest" && /usr/sbin/chown -R "$uid:$gid" "$dest"; then echo "OK $id $dest"; else echo "FAIL $id"; fi
        }

        # startup enable|disable LABEL PLIST: switches a launch daemon for everyone. The file stays.
        startup() {
          local label="$2"
          case "$label" in "" | *[!A-Za-z0-9._-]* | [Cc][Oo][Mm].[Aa][Pp][Pp][Ll][Ee].*) echo "REFUSED startup"; return ;; esac
          plain "$3" && [ "${REL%/*}" = Library/LaunchDaemons ] && [ -f "$FULL" ] || { echo "REFUSED startup"; return; }
          case "$FULL" in *.plist) ;; *) echo "REFUSED startup"; return ;; esac
          case "$1" in
            enable) change /bin/launchctl enable "system/$label" && { change /bin/launchctl bootstrap system "$FULL" 2>/dev/null; true; } ;;
            disable) change /bin/launchctl disable "system/$label" && { change /bin/launchctl bootout "system/$label" 2>/dev/null; true; } ;;
            *) echo "REFUSED startup"; return ;;
          esac && echo "OK startup" || echo "FAIL startup"
        }

        # size PATH: the size, in kilobytes, of another account's home folder.
        size() {
          plain "$1" || { echo "REFUSED size"; return; }
          case "$REL" in Users/Shared | Users/Guest | "Users/Deleted Users" | Users/*/*) echo "REFUSED size"; return ;; Users/?*) ;; *) echo "REFUSED size"; return ;; esac
          [ -d "$FULL" ] || { echo "REFUSED size"; return; }
          /usr/bin/du -skP "$FULL"
        }

        # task ID [DATE...]: one of Optimize's tasks that needs an administrator. Prints OK ID or FAIL ID.
        task() {
          local id="$1" date
          shift
          case "$id" in
            periodic-maintenance) change /usr/sbin/periodic daily weekly monthly ;;
            repair-home-permissions) change /usr/sbin/diskutil resetUserPermissions / "$uid" ;;
            purge-memory) change /usr/sbin/purge ;;
            delete-local-snapshots)
              for date in "$@"; do
                case "$date" in
                  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]) ;;
                  *) echo "FAIL $id"; return ;;
                esac
                change /usr/bin/tmutil deletelocalsnapshots "$date" || { echo "FAIL $id"; return; }
              done ;;
            remove-stuck-wallpaper-downloads)
              change /usr/bin/find /private/var/folders -mindepth 5 -maxdepth 7 \
                -path '/private/var/folders/*/*/T/com.apple.idleassetsd/*' -type f -name 'CFNetworkDownload_*.tmp' -mmin +60 -delete \
                2>/dev/null
              true ;;
            reset-icon-cache)
              change /usr/bin/find /Library/Caches/com.apple.iconservices.store -mindepth 1 -maxdepth 1 -exec /bin/rm -rf {} + \
                && { change /usr/bin/killall Dock; true; } ;;
            flush-dns) change /usr/bin/dscacheutil -flushcache && change /usr/bin/killall -HUP mDNSResponder ;;
            rebuild-spotlight) change /usr/bin/mdutil -E / ;;
            restart-spotlight) change /usr/bin/killall mds; true ;;
            *) echo "FAIL $id"; return ;;
          esac && echo "OK $id" || echo "FAIL $id"
        }

        # uninstall: takes back this account's password-free use of the helper, and the helper once no account uses it.
        uninstall() {
          local rule="/private/etc/sudoers.d/givemyspaceback_${user//[^A-Za-z0-9_]/_}" others
          change /bin/rm -f "$rule" || { echo "FAIL uninstall"; return; }
          others="$(/bin/ls /private/etc/sudoers.d 2>/dev/null | /usr/bin/grep -c '^givemyspaceback_')"
          [ "$others" = 0 ] && change /bin/rm -f "$self"
          echo "OK uninstall"
        }

        case "${1:-}" in
          remove) [ "$#" = 5 ] && remove "$2" "$3" "$4" "$5" || echo "FAIL -" ;;
          startup) [ "$#" = 4 ] && startup "$2" "$3" "$4" || echo "REFUSED startup" ;;
          size) [ "$#" = 2 ] && size "$2" || echo "REFUSED size" ;;
          task) [ "$#" -ge 2 ] && { shift; task "$@"; } || echo "FAIL -" ;;
          uninstall) uninstall ;;
          *) echo "unknown command: ${1:-}" >&2; exit 1 ;;
        esac
        """#
}
