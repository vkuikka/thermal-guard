<p align="center"><img src="docs/images/banner.png" alt="The Thermal Guard logo: a thermometer with lines around it" width="830"></p>

# Thermal Guard

Thermal Guard is a menu bar app for macOS. It shows the CPU temperature, warns you when the Mac gets too hot, and lets you control the fans.

<p align="center">
  <img src="docs/images/status.png" alt="The Status tab: CPU temperature, CPU speed, fan speeds and charts" width="270" align="top">
  <img src="docs/images/sensors.png" alt="The Sensors tab: all temperature sensors" width="270" align="top">
  <img src="docs/images/settings.png" alt="The Settings tab: the fan curve and the alert settings" width="270" align="top">
</p>

- Shows the CPU temperature in the menu bar.
- Shows how much heat slows the CPU down.
- Warns you at 90°C and at 98°C with a notification and a sound. You can change both temperatures.
- Sets the fan speed: Auto, your own fan curve, a fixed speed or Max.
- Lists all temperature sensors and the apps that use the most CPU.
- Does not use the network.

## Install

You need macOS 14 or later. Right now the app works on Intel Macs. Support for Apple silicon is in progress.

```sh
brew install --cask vkuikka/tap/thermal-guard
```

You can also download the zip from [Releases](https://github.com/vkuikka/thermal-guard/releases), or build the app yourself with Xcode 15 or later:

```sh
git clone https://github.com/vkuikka/thermal-guard.git
cd thermal-guard
./build.sh --install
```

## Fan control

macOS does not let normal apps change the fan speed. When you click "Allow fan control" in Settings, macOS asks for your admin password once and installs a small helper. The helper can only set the fan speed. Without it, the app still shows the temperatures and the alerts.

## Uninstall

With Homebrew: `brew uninstall --cask thermal-guard`. This also removes the fan helper.

Without Homebrew:

1. In Settings, click the info icon next to "Fans" and then "Stop allowing fan control". This removes the helper.
2. Quit the app and delete `Thermal Guard.app`.

## Apple Music

macOS opens Apple Music when you press the play key and nothing else plays sound. If you turn on "Keep Apple Music closed" in Settings, Thermal Guard closes it each time. It can also open Spotify and start the music there. Both are off by default.

## More

[docs/development.md](docs/development.md) describes how the app works. The license is [MIT](LICENSE).
