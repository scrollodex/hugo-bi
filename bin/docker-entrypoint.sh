#!/bin/sh

echo I am in docker-entrypoint.sh

set -e

function containerdata() {
  echo '========== WORKING ON ${APPNAME} =========='
  echo 'RUNNING OUT OF:' "$(pwd)"
}

function externaldata() {
  echo '========== WORKING ON /data =========='
  # Modify the data outside the container, mounted at /data
  cd /data
  echo 'RUNNING OUT OF:' "$(pwd)"
}

function prep() {
  echo '========== PREP =========='
  # Set PATH
  export PATH=/usr/local/bin:/usr/local/go/bin:"$PATH"

  # Make sure destination dirs exist.
  mkdir -p public/entry
  mkdir -p content/entry
}

function cgroup_report() {
  # Debugging "exited with code: 128": record memory limit/peak and OOM counters.
  for f in memory.max memory.current memory.peak memory.events; do
    [ -r /sys/fs/cgroup/$f ] && echo "ENTRYPOINT: $f: $(tr '\n' ' ' < /sys/fs/cgroup/$f)"
  done
  return 0
}

function run_dyngo() {
  echo '========== DYNGO =========='
    # We could just run: dyngo "$@"
    # ...but that wouldn't allow us to collect diagnostics when it crashes. Therefore, here's
    # a ton of code to catch failures and report problems.  We added this when we suspected
    # huge was using more memory than our VM was allocated.... which turned out to be true.
    
    # This shell is PID 1. Run dyngo as a child (rather than exec) so we can
    # log how it exits and which signals the platform sends us.
    cgroup_report
    dyngo "$@" &
    child=$!
    trap 'echo "ENTRYPOINT: got SIGTERM, forwarding to dyngo ($child)"; cgroup_report; kill -TERM $child 2>/dev/null' TERM
    trap 'echo "ENTRYPOINT: got SIGINT, forwarding to dyngo ($child)"; kill -INT $child 2>/dev/null' INT
    set +e
    while : ; do
      wait $child
      rc=$?
      # wait also returns (rc>128) when a trap fires; keep waiting if dyngo lives.
      kill -0 $child 2>/dev/null || break
    done
    set -e
    echo "ENTRYPOINT: dyngo exited rc=$rc (rc>128 means killed by signal $((rc-128)); 9=SIGKILL, often OOM)"
    cgroup_report
    exit $rc
    # dyngo >> public/buildlog.txt
}

function run_populate() {
  echo '========== POPULATE =========='
    air2hugo "$@"
}

function run_version() {
  echo '========== VERSION =========='
    hugo version "$@"
}

function run_generate() {
  echo '========== GENERATE =========='
    # /data is the host checkout, whose resources/_gen is not the image's
    # prebuilt CSS cache. Allow hugo to (re)generate it here; the "always"
    # setting from the Dockerfile is only for the memory-limited server.
    HUGO_BUILD_USERESOURCECACHEWHEN=fallback hugo "$@"
}

# Initialize and validate globals

export APPNAME=$(cat .appname)
case "$APPNAME" in
  hugo-bi)
    ;;
  hugo-poly)
    ;;
  *)
    echo "Error!  Invalid appname."
    echo APPNAME="$APPNAME"
    exit 1
    ;;
esac

# Print debugging info
echo APPNAME="$APPNAME" COUNT="$#" ARGV="$@"

# No args?  Default to running the server.
if [[ $# -lt 1 ]]; then
  set - dyngo
fi

# Run the appropriate commands.

# First arg is the command
CMD="$1" ; shift
case "$CMD" in
  version)
    echo "STARTING: VERSION"
    containerdata
    run_version "$@"
    ;;
  dyngo)
    echo "STARTING: DYNGO SERVER"
    containerdata
    prep
    #run_populate
    #run_generate
    run_dyngo "$@"
    ;;
  populate)
    echo "STARTING: POPULATING REPO (writing to external /data)"
    externaldata
    prep
    run_populate "$@"
    ;;
  generate)
    echo "STARTING: GENERATING PAGES (writing to external /data)"
    externaldata
    prep
    run_generate "$@"
    ;;
  *)
    echo "EXITING: Unknown command '$CMD'"
    ;;
esac
