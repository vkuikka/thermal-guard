# The Homebrew cask. scripts/release.sh copies it to the tap repo and sets version and sha256.
cask "thermal-guard" do
  version "0"
  sha256 "0"

  url "https://github.com/vkuikka/thermal-guard/releases/download/v#{version}/ThermalGuard-#{version}.zip"
  name "Thermal Guard"
  desc "Menu bar app that shows the CPU temperature and controls the fans"
  homepage "https://github.com/vkuikka/thermal-guard"

  depends_on arch: :x86_64
  depends_on macos: :sonoma

  app "Thermal Guard.app"

  uninstall quit:   "com.vkuikka.thermalguard",
            delete: [
              "/etc/sudoers.d/thermal-guard",
              "/usr/local/libexec/thermal-guard-helper",
            ]

  zap trash: "~/Library/Preferences/com.vkuikka.thermalguard.plist"
end
