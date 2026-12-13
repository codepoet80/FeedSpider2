#!/bin/bash

mydir=$(cd `dirname $0` && pwd)
mkdir -p $mydir/bin/

if [ "$1" = "clean" ]; then
    echo "Cleaning up..."
    rm -rf $mydir/bin/*
    rm -rf $mydir/bin/www/*
    rm -rf $mydir/enyo-app/deploy/*
    rm -rf $mydir/enyo-app/build/*
    exit
fi

www=0
webOS=0
android=0
verbose=
for arg in "$@"; do
    if [ "$arg" = 'webos' ]; then
        webOS=1
    fi
    if [ "$arg" = 'luneos' ]; then
        webOS=1
    fi
    if [ "$arg" = 'android' ]; then
        android=1
    fi
    if [ "$arg" = 'www' ]; then
        www=1
    fi
    if [ "$arg" = 'web' ]; then
        www=1
    fi
    if [ "$arg" = '-v' ]; then
        verbose="-v"
    fi
done

if [[ $www -eq 0 ]] && [[ $webOS -eq 0 ]] && [[ $android -eq 0 ]] ; then
    echo "No build target specified"
    echo "Allowed: webos luneos www android"
    echo "(or any combination)"
    exit
fi

# Enyo, Onyx and Layout are submodules of webOSArchive's forks (branch
# 2.5-webosarchive, set in .gitmodules), shared by all the Enyo 2 apps. Every
# build moves them to that branch's head, so a framework fix reaches this app at
# its next build; commit the moved pointers with the build. Fix the framework in
# the fork, never here. ENYO_PIN=1 builds exactly what is pinned (e.g. to rebuild
# an old release).
update_enyo() {
    local sm before after
    for sm in enyo-app/enyo enyo-app/lib/onyx enyo-app/lib/layout; do
        # Check out only a submodule that isn't there yet (a fresh clone). A plain
        # "submodule update" would put every one back on the commit this repo
        # records, undoing an uncommitted move or a commit checked out on purpose.
        if [ ! -e "$mydir/$sm/.git" ]; then
            git -C "$mydir" submodule update --init --quiet "$sm" || {
                echo "Error: could not check out $sm" >&2
                exit 1
            }
        fi
        if [ -n "$(git -C "$mydir/$sm" status --porcelain)" ]; then
            echo "WARNING: $sm has local changes; leaving it where it is"
            continue
        fi
        before=$(git -C "$mydir/$sm" rev-parse --short HEAD)
        if [ "${ENYO_PIN:-0}" = "1" ]; then
            git -C "$mydir" submodule update --quiet "$sm"
            after=$(git -C "$mydir/$sm" rev-parse --short HEAD)
            [ "$before" != "$after" ] && echo "Enyo: $sm back to its pinned $after (ENYO_PIN=1)"
            continue
        fi
        if ! git -C "$mydir" submodule update --remote --quiet "$sm" 2>/dev/null; then
            echo "WARNING: could not update $sm (offline?); building $before"
            continue
        fi
        after=$(git -C "$mydir/$sm" rev-parse --short HEAD)
        if [ "$before" != "$after" ]; then
            echo "Enyo: $sm moved $before -> $after:"
            git -C "$mydir/$sm" log --oneline "$before..$after" | sed 's/^/    /'
        fi
    done
}
update_enyo

if [ $webOS -eq 1 ]; then
    echo "Building for LuneOS/webOS..."
    rm -rf $mydir/bin/*.ipk
    rm -rf $mydir/bin/www/*
    cp -f $mydir/cordova-webos.js $mydir/enyo-app/cordova.js
    $mydir/enyo-app/tools/deploy.sh -w $verbose
    mv $mydir/enyo-app/deploy/bin/*.ipk $mydir/bin/
else
    echo "Building for www..."
    $mydir/enyo-app/tools/deploy.sh $verbose
fi

if [ $android -eq 1 ]; then
    echo "Building for Android..."
    rm -rf $mydir/bin/*.apk

    # Check if Cordova dependencies are installed
    if [ ! -d "$mydir/cordova-wrapper/node_modules" ]; then
        echo "Installing Cordova dependencies..."
        cd $mydir/cordova-wrapper
        npm install
        cd $mydir
    fi

    # Ensure www directory exists
    mkdir -p $mydir/cordova-wrapper/www

    dirname=$mydir/cordova-wrapper
    cd $mydir/cordova-wrapper
    cordova platform add android
    echo "Copying to Cordova..."
    cp -R $mydir/enyo-app/deploy/* $mydir/cordova-wrapper/www
    cd $mydir/cordova-wrapper
    echo "Building Cordova..."
    cordova build android

    # Extract app name from package.json and rename APK
    appname=$(grep '"name"' $mydir/cordova-wrapper/package.json | head -1 | sed 's/.*"name": *"\([^"]*\)".*/\1/')
    cp $mydir/cordova-wrapper/platforms/android/app/build/outputs/apk/debug/app-debug.apk $mydir/bin/${appname}-debug.apk
fi

echo "Cleaning up..."
if [ $www -eq 1 ]; then
    mkdir -p $mydir/bin/www
    cp -R $mydir/enyo-app/deploy/* $mydir/bin/www/
fi
rm -rf $mydir/enyo-app/deploy/*
rm -rf $mydir/enyo-app/build/*

echo
echo "Build output at: $mydir/bin/"
ls $mydir/bin/
