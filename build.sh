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
release=0
verbose=
argcordova=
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
    if [ "$arg" = '--release' ]; then
        release=1
        argcordova="$argcordova--release "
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
    rm -rf $mydir/cordova-wrapper/www/*

    # Check if Cordova dependencies are installed
    if [ ! -d "$mydir/cordova-wrapper/node_modules" ]; then
        echo "Installing Cordova dependencies..."
        cd $mydir/cordova-wrapper
        npm install
        cd $mydir
    fi

    # Ensure www directory exists
    mkdir -p $mydir/cordova-wrapper/www

    # Copy the app in first: platform add needs config.xml's icon (www/iconff-256.png)
    echo "Copying to Cordova..."
    cp -R $mydir/enyo-app/deploy/* $mydir/cordova-wrapper/www

    cd $mydir/cordova-wrapper

    # Read the cordova-android version package.json pins before anything else:
    # "platform remove" below also deletes it from package.json.
    cdvandroid=$(sed -n 's/.*"cordova-android"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' package.json | head -1)
    if [ -z "$cdvandroid" ]; then
        echo "Error: no cordova-android version in cordova-wrapper/package.json" >&2
        exit 1
    fi

    # Start from a fresh platform, so config.xml and the plugins are applied anew
    if [ -d "platforms/android" ]; then
        echo "Removing old Android platform..."
        cordova platform remove android
    fi

    # Add the cordova-android that package.json pins. A bare "platform add android"
    # can take the newest release instead and rewrite package.json to match.
    echo "Adding Android platform (cordova-android@$cdvandroid)..."
    cordova platform add "android@$cdvandroid" || exit 1

    # Keep the APK's versionName in step with appinfo.json. No android-versionCode:
    # Cordova derives it from the version (2.4.1 -> 20401), so it rises with
    # every release, as F-Droid needs.
    appver=$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' $mydir/enyo-app/appinfo.json | head -1)
    sed -i.bak -E "s/(<widget [^>]*) version=\"[^\"]*\"/\1 version=\"$appver\"/" $mydir/cordova-wrapper/config.xml
    rm -f $mydir/cordova-wrapper/config.xml.bak

    # Signing: cordova reads cordova-wrapper/build.json (git-ignored), or set
    # FEEDSPIDER_BUILD_JSON to a config kept outside the repo, so the keystore
    # password never has to live in this tree.
    if [ $release -eq 1 ] && [ -n "${FEEDSPIDER_BUILD_JSON:-}" ]; then
        argcordova="$argcordova--buildConfig=$FEEDSPIDER_BUILD_JSON "
    fi

    echo "Building Cordova..."
    cordova build android $argcordova || exit 1

    if [ $release -eq 1 ]; then
        # Release builds are what the webOS Archive F-Droid repo takes from GitHub
        # releases (its sources/ entry matches feedspider-*-release.apk).
        cp $mydir/cordova-wrapper/platforms/android/app/build/outputs/apk/release/*.apk $mydir/bin/feedspider-${appver}-release.apk || exit 1
    else
        # Extract app name from package.json and rename APK
        appname=$(grep '"name"' $mydir/cordova-wrapper/package.json | head -1 | sed 's/.*"name": *"\([^"]*\)".*/\1/')
        cp $mydir/cordova-wrapper/platforms/android/app/build/outputs/apk/debug/app-debug.apk $mydir/bin/${appname}-debug.apk || exit 1
    fi
    cd $mydir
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
