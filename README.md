# Mod-Multiplayer-VI

An open-source free-roam multiplayer prototype for GTA VI running in Darner. Two local clients can enter the map without loading a story save. The host validates spawn positions, assigns entity IDs, and distributes spawn, removal, position, and heading updates. Players interact inside the game.

**Current support: two clients on one machine. Internet hosting and sessions with three or more players require code changes.** See [Public hosting and larger sessions](#public-hosting-and-larger-sessions).

## Requirements

- x64 Windows, PowerShell 7, Git, Rust via rustup, and Visual Studio Build Tools with Desktop development with C++ and a Windows SDK.
- A local game installation supported by Darner and an initialized Darner profile with `darner-settings.txt` and the `Player` and `SettingsProfileSettings` containers.
- The game build identified by Darner as **Xbox Series master**, with BLAKE3 hash `b99f876b74d4a77f03af5f878223b27bd647b5c35a79d5decd9f716504239e93`. The client checks the build before installing the mod's engine hooks.

The repository ships source code, tests, and documentation. Each player supplies their own game installation and local profile. [Darner source repository](https://git.gtahub.st/TrustNo1/Darner)

## Build

Run this command from the repository root:

```powershell
pwsh -NoProfile -File .\Build.ps1
```

The script checks out Darner revision `8758f2b32103ee0ffb894b66861fc922b7794788` in `tools-src/Darner-native-trace`, applies the mod patch, and builds with Darner's pinned toolchain. Use `-Upstream` to supply a local Git checkout containing that revision.

## Play on localhost

Close any running Darner instances. Set the two paths to your own installation and start the host:

```powershell
$gameRoot = 'D:\Games\GTA-VI'
$profileRoot = 'D:\Darner\profile'
pwsh -NoProfile -File .\multiplayer-native\Start-CharacterTrace.ps1 -GameRoot $gameRoot -ProfileRoot $profileRoot -Visible -FreeWorld -HostLocal -WorldSeconds 0
```

Once your character appears, open a second PowerShell window in the repository root and join using the same paths:

```powershell
$gameRoot = 'D:\Games\GTA-VI'
$profileRoot = 'D:\Darner\profile'
pwsh -NoProfile -File .\multiplayer-native\Start-CharacterTrace.ps1 -GameRoot $gameRoot -ProfileRoot $profileRoot -Visible -FreeWorld -LoopbackPort 36623 -WorldSeconds 0
```

Walk a few steps to separate the avatars. Both start at the same point with the same default model and outfit. Each client uses an isolated session profile in `multiplayer-native/runs`. Use `-StreamlineDir` or `-FidelityFxDir` if your graphics SDKs are installed in custom locations.

## Public hosting and larger sessions

The dedicated Rust host can run without Darner, a GPU, or the game files. The current host and client both use `127.0.0.1`. The host accepts at most two players, and each client can render only one remote avatar. Port forwarding alone cannot make this build playable over the internet, and increasing the host's player limit alone leaves the client unable to display additional players.

### Changes required before deployment

1. **Connect across machines.** Add a configurable bind address and port to the host, and a hostname or IP address and port to the client launcher. Keep the loopback default for local testing and remove the local-listener requirement for remote joins.
2. **Authenticate the session.** Authenticate joins, encrypt and authenticate traffic, and associate each movement stream with the authenticated player. Add connection and message rate limits, reconnect handling, and movement validation on the host. Players connect only to the host, which keeps player addresses out of messages sent to other players.
3. **Support multiple remote avatars.** Replace each client's single remote-avatar slot with a registry keyed by server entity ID. Track creation, interpolation, and removal for every visible entity. Limit updates to relevant entities, then test three or more clients before increasing the advertised capacity.
4. **Verify remote play.** Start with an invite-only LAN test across separate machines. Then test across separate networks for join and reconnect, movement in both directions, avatar removal, packet loss, and server tick and bandwidth limits.

### Where to run it once remote play is supported

- Use a VPS or dedicated machine with a public IP address and control over inbound ports. Run the headless Rust host as a dedicated operating-system service with automatic restart and logs. Each player runs Darner and the mod locally.
- If the hosted build keeps the current TCP control and UDP movement channels, allow both protocols on the configured game port in the cloud and operating-system firewalls. `36623` is the example port used by the local free-roam launcher. Restrict access to the test group during staging. [Example cloud firewall setup](https://docs.digitalocean.com/products/networking/firewalls/how-to/configure-rules/)
- Give players the host's address and port once the launcher supports remote joins. Test from outside the host's network before opening enrollment.

## Beta status

Two localhost clients were tested entering free roam, seeing each other move and turn, and removing the remote replica when a player disconnected. Across 193 simultaneous samples, the 95th-percentile position error was 0.221 m in one direction and 0.229 m in the other. Heading error at the same percentile was approximately 23–24 degrees. The client removed the remote avatar about 60 ms after it received the disconnect event.

The prototype uses a fixed starting area. Local movement and ambient population run independently on each client. Networked clothing, animations, vehicles, NPCs, shared objects, and voice are pending.

- [Architecture and tests (Spanish)](docs/arquitectura.md)
- [Host and protocol source](multiplayer-native)
- [Darner patch](patches/darner-multiplayer.patch)

## License

The project source is licensed under [GPL-3.0-or-later](LICENSE). Darner is obtained separately and retains its license notices. The project is independent of Rockstar Games and FiveM.
