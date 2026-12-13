<p align="center"><img src="docs/images/banner.png" alt="The Thermal Guard logo: a thermometer with lines around it" width="830"></p>

# Thermal Guard

Thermal Guard is a menu bar app for macOS. It shows the CPU temperature, warns you when the Mac gets too hot, and lets you control the fans.

<p align="center">
  <img src="docs/images/status.png" alt="The Status tab: CPU temperature, CPU speed, fan speeds and charts" width="195" align="top">
  <img src="docs/images/power.png" alt="The Power tab: the power of the CPU, GPU, memory, Neural Engine and the whole Mac, and the battery time" width="195" align="top">
  <img src="docs/images/sensors.png" alt="The Sensors tab: the temperatures of the CPU cores, the chips and the case" width="195" align="top">
  <img src="docs/images/settings.png" alt="The Settings tab: the fan curve and the alert settings" width="195" align="top">
</p>

- Shows the CPU temperature in the menu bar.
- Shows how much heat slows the CPU down.
- Warns you with a notification and a sound when the CPU gets too hot. You can change the temperatures.
- Sets the fan speed: Auto, your own fan curve, a fixed speed or Max.
- Lists all temperature sensors and the apps that use the most CPU.
- Shows the power of the CPU, GPU, memory and the whole Mac, how long the battery lasts, and the power from the charger. A stress test finds the highest power.
- Option-click the menu bar icon to see every sensor the app can read, with the names that macOS gives them.

## Install

You need macOS 14 or later, on an Intel Mac or a Mac with Apple silicon.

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
