#!/bin/sh
# Porter Importer for Linux and Steam Deck. Starts porter-importer.py, which lies next to this file.
here=$(cd -- "$(dirname -- "$0")" && pwd)

# Keeps the window open at the end, so the last words can be read.
finish() {
	if [ -t 0 ]; then
		echo
		printf '  Press Enter to close. '
		read -r _
	fi
	exit "$1"
}

# Started by a double click there may be no window to show anything in, so one is opened.
if [ ! -t 1 ] && [ -z "$PORTER_WINDOW" ]; then
	PORTER_WINDOW=1
	export PORTER_WINDOW
	for t in konsole ptyxis kgx gnome-terminal xfce4-terminal mate-terminal alacritty kitty foot xterm; do
		command -v "$t" >/dev/null 2>&1 || continue
		case $t in
			ptyxis | gnome-terminal | kgx) exec "$t" -- sh "$here/porter-importer.sh" ;;
			xfce4-terminal | mate-terminal) exec "$t" -x sh "$here/porter-importer.sh" ;;
			kitty | foot) exec "$t" sh "$here/porter-importer.sh" ;;
			*) exec "$t" -e sh "$here/porter-importer.sh" ;;
		esac
	done
fi

if [ ! -f "$here/porter-importer.py" ]; then
	echo "  porter-importer.py is missing next to this file. Extract the whole zip first."
	finish 1
fi
if ! command -v python3 >/dev/null 2>&1; then
	echo "  Python 3 is needed and was not found. Install the package python3 and start this again."
	finish 1
fi
python3 "$here/porter-importer.py" "$@"
code=$?
echo
echo "  Porter Importer is not running any more."
finish "$code"
