# Android SDK + emulator for app development and T3 Code's device tools.
#
# T3 Code finds the SDK through $ANDROID_HOME and requires platform-tools/adb,
# emulator/emulator and cmdline-tools/latest/bin/avdmanager inside it. nixpkgs
# installs cmdline-tools under its version number (e.g. cmdline-tools/24.0), so
# the SDK is wrapped to add the `latest` alias T3 expects.
#
# The SDK is read-only in the store; AVDs live in ~/.android/avd:
#   avdmanager create avd -n pixel-36 -k "system-images;android-36;google_apis_playstore;x86_64" -d pixel_8
{ lib, pkgs, ... }:

let
  composition = pkgs.androidenv.composeAndroidPackages {
    # Android 16, matching the S24. Bump together with the system image.
    platformVersions = [ "36" ];
    buildToolsVersions = [ "latest" ];
    includeEmulator = true;
    includeSystemImages = true;
    # Play Store image so real apps (e.g. YouTube Music) can be installed.
    systemImageTypes = [ "google_apis_playstore" ];
    abiVersions = [ "x86_64" ];
  };

  sdkRoot = "${composition.androidsdk}/libexec/android-sdk";

  androidSdk = pkgs.runCommand "android-sdk-with-latest-cmdline-tools" { } ''
    root=$out/libexec/android-sdk
    mkdir -p $root/cmdline-tools $out/bin
    shopt -s dotglob
    for f in ${sdkRoot}/*; do
      [ "$(basename "$f")" = cmdline-tools ] || ln -s "$f" $root/
    done
    for f in ${sdkRoot}/cmdline-tools/*; do
      ln -s "$f" $root/cmdline-tools/
    done
    set -- ${sdkRoot}/cmdline-tools/*
    ln -s "$1" $root/cmdline-tools/latest
    ln -s ${composition.androidsdk}/bin/* $out/bin/
  '';

  androidHome = "${androidSdk}/libexec/android-sdk";
in
{
  nixpkgs.config.android_sdk.accept_license = true;

  environment.sessionVariables = {
    ANDROID_HOME = androidHome;
    ANDROID_SDK_ROOT = androidHome;
  };

  environment.systemPackages = [
    # Win over modules/desktop's android-tools so adb client and server match.
    (lib.hiPrio androidSdk)
    # T3 Code encodes the emulator stream with ffmpeg's libx264.
    pkgs.ffmpeg
  ];

  users.users.ufuk.extraGroups = [ "kvm" ];
}
