"""Prepare the separate Developer ID build. No activation or profile installation."""
from pathlib import Path
import os
import plistlib
import re
import subprocess
import shutil

host = Path("build/signed/Bandly.app/Contents")
identifier = os.environ["BUNDLE_ID"]
team = os.environ["TEAM_ID"]
if not re.fullmatch(r"[A-Z0-9]{10}", team) or not re.fullmatch(r"[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+", identifier):
    raise ValueError("Check TEAM_ID and BUNDLE_ID")
provider = identifier + ".filter"
extension = host / "Library/SystemExtensions" / (provider + ".systemextension") / "Contents"
extension.joinpath("MacOS").mkdir(parents=True, exist_ok=True)
shutil.copy2("build/BandlyFilter", extension / "MacOS/BandlyFilter")
info = plistlib.loads(Path("mac/Info.plist").read_bytes())
info.update(CFBundleIdentifier=identifier, NSSystemExtensionUsageDescription="Block new outbound connections for apps you select.")
(host / "Info.plist").write_bytes(plistlib.dumps(info))
(extension / "Info.plist").write_bytes(plistlib.dumps(dict(
    CFBundleIdentifier=provider, CFBundleExecutable="BandlyFilter", CFBundleName="Bandly Filter",
    CFBundleVersion=info["CFBundleVersion"], CFBundleShortVersionString=info["CFBundleShortVersionString"],
    CFBundlePackageType="SYSX", LSMinimumSystemVersion="14.0",
    NSSystemExtensionUsageDescription=info["NSSystemExtensionUsageDescription"],
    NetworkExtension=dict(NEMachServiceName=team+"."+provider,
        NEProviderClasses={"com.apple.networkextension.filter-data":"BandlyFilter.FilterDataProvider"})
)))
for directory, bundle, profile in [(extension, provider, "FILTER_PROFILE"), (host, identifier, "HOST_PROFILE")]:
    entitlements = {
        "com.apple.application-identifier":team+"."+bundle,
        "com.apple.developer.team-identifier":team,
        "com.apple.developer.networking.networkextension":["content-filter-provider-systemextension"]
    }
    if directory == host:
        entitlements["com.apple.developer.system-extension.install"] = True
    profile_path = os.environ[profile]
    allowed = plistlib.loads(subprocess.check_output(["security","cms","-D","-i",profile_path]))["Entitlements"]
    for key, value in entitlements.items():
        if isinstance(value,list):
            if not set(value).issubset(allowed.get(key,[])):
                raise ValueError(f"{profile} missing {key}")
        elif allowed.get(key) != value:
            raise ValueError(f"{profile} mismatch for {key}")
    shutil.copyfile(profile_path, directory / "embedded.provisionprofile")
    ent = Path("build/signed") / (bundle+".entitlements")
    ent.write_bytes(plistlib.dumps(entitlements))
    subprocess.run(["codesign","--force","--options","runtime","--timestamp","--sign",os.environ["SIGN_IDENTITY"],
                    "--entitlements",str(ent),str(directory.parent)],check=True)
subprocess.run(["codesign","--verify","--strict","--deep",str(host.parent)],check=True)
