#!/bin/bash
# Put another installer into the RUNNING desktop container (started by run.sh), keeping everything already installed in it:
# the way to test an upgrade over an existing old install. It does not rebuild or restart the container.
#
#   test/desktop/drop.sh [path/to/WayPointMU-Setup] [name-on-the-desktop]
#
# The file lands on the Desktop and in ~/Downloads as WayPointMU-Setup-NEW (or the name you give), executable, owned by the
# desktop user. Environment: NAME (container name, wpmu-installer-desktop).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
setup=${1:-$here/../../dist/WayPointMU-Setup}
as=${2:-WayPointMU-Setup-NEW}
name=${NAME:-wpmu-installer-desktop}
[ -f "$setup" ] || { echo "no installer at $setup" >&2; exit 1; }
docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null | grep -q true || { echo "container $name is not running (start it with run.sh first)" >&2; exit 1; }
H=$(docker exec "$name" getent passwd abc | cut -d: -f6)
for d in Desktop Downloads; do
  docker cp "$setup" "$name:$H/$d/$as"
  docker exec -u root "$name" sh -c "chown abc:abc '$H/$d/$as' && chmod 0755 '$H/$d/$as'"
done
echo "$as is on the Desktop and in Downloads of $name (installed things were not touched)"
