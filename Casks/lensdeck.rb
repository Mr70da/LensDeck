# Homebrew cask for LensDeck. This repository doubles as its tap:
#   brew tap mr70da/lensdeck https://github.com/Mr70da/LensDeck
#   brew install --cask lensdeck
# The release workflow updates version and sha256 after every release.
cask "lensdeck" do
  version "1.4.0"
  sha256 "0bf013b1d9acb36b849a95e4612071787ad77b76501d5a84090a052f82d2a595"

  url "https://github.com/Mr70da/LensDeck/releases/download/v#{version}/LensDeck-#{version}.zip"
  name "LensDeck"
  desc "3D movies, VR video, VR websites and a virtual desktop for AR glasses"
  homepage "https://github.com/Mr70da/LensDeck"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :ventura

  app "LensDeck.app"

  zap trash: [
    "~/Library/Application Support/LensDeck",
    "~/Library/Caches/LensDeck",
    "~/Library/Preferences/io.github.mr70da.lensdeck.plist",
    "~/Library/Saved Application State/io.github.mr70da.lensdeck.savedState",
  ]

  caveats <<~EOS
    LensDeck is free and open source but not signed with a paid Apple developer ID, so the first time
    macOS may say it can't check it. Open System Settings › Privacy & Security and click "Open Anyway"
    next to LensDeck (only once).
  EOS
end
