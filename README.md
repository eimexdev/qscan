<img src="assets/icon.svg" width="64" height="64" alt="">

# qScan

Scan a room with an iPhone Pro, tap Send, and your agent has it in the project folder, ready for CAD.
The phone sends straight to your computer (macOS, Linux or Windows) over an encrypted peer-to-peer connection.

## Set up

Paste this to your coding agent:

> Install qScan on this computer and connect it to my iPhone. On macOS or Linux run
> `curl -fsSL https://raw.githubusercontent.com/eimexdev/qscan/main/install.sh | sh`, on Windows run
> `irm https://raw.githubusercontent.com/eimexdev/qscan/main/install.ps1 | iex` in PowerShell. Then run `qscan guide`
> to learn how to use it, run `qscan pair`, and show me the code and the link it prints.

Or do it yourself. The same line updates it later.

```sh
# macOS (Apple silicon) and Linux (x86-64)
curl -fsSL https://raw.githubusercontent.com/eimexdev/qscan/main/install.sh | sh
```

```powershell
# Windows, in PowerShell
irm https://raw.githubusercontent.com/eimexdev/qscan/main/install.ps1 | iex
```

Then `qscan pair`, once, and scan the code it shows with the app.

The app needs an iPhone Pro and, for now, a Mac with Xcode to put it there: put your own team and bundle
identifier in `ios/project.yml`, plug the phone in and run `scripts/install-phone`.

## Use

Press New Scan, walk the room, press Finish. The phone works out what each piece of
furniture is. Then tap Send. On the computer:

```sh
qscan receive kitchen               # puts the scan in ./kitchen
qscan clean kitchen                 # square walls, closed corners
qscan export kitchen room.step      # also .dxf .svg .png .obj .stl .json
```

Send and receive can happen in either order, as long as the app is open. Nothing runs on the computer in
between, and it keeps no other copy of the scan. With several computers, pair each one and Send asks which.

`qscan help` lists everything. **For a coding agent**, say "use qscan": `qscan guide` tells it the rest.

## How it works

- `blood/`: the `qscan` command, and `phone.blood`, which is linked into the app. Plans, mesh files, camera
  geometry and the transfer format are one piece of code on both ends. The STEP and DXF writers are here too.
- `ios/`: what has to be Swift. The screens, Apple's RoomPlan (finds walls and furniture) and ARKit (the LiDAR
  mesh and photos). `project.yml` makes the Xcode project (XcodeGen).
- Names: RoomPlan calls most furniture "storage". `blood/naming.blood` picks the clearest photos of each
  thing, the phone's own language model (Apple Intelligence, iOS 27) says what they show, and the answer most
  photos agree on wins, if it fits the measured size. The photos never leave the phone for this.
- Between them: [iroh](https://iroh.computer), a library in the app, and the `dumbpipe` tool inside `qscan`.
  It connects the two directly when the networks allow and passes encrypted data through a public relay
  when they don't. Nothing is stored on the way.

## Build it

`scripts/install` builds and installs the command on macOS or Linux. It needs
[Blood](https://github.com/anomalyco/blood) 0.0.28; Windows also needs LLVM and the Visual Studio C++ build tools,
and builds with `scripts/fetch-tools` in Git Bash, then `cd blood; blood build -o ../build/qscan.exe`.

## Check it

```sh
cd blood && blood test
scripts/fake_phone.py build/qscan /tmp/room      # a made-up phone, over a real connection
cd ios && xcodegen && xcodebuild test -project QScan.xcodeproj -scheme QScan -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

In the simulator, New Scan makes a sample room.

## Release it

Set the version in `blood/package.blood`, `blood/main.blood` (`VERSION`) and `ios/project.yml`, merge, then:

```sh
git tag v0.1.1 && git push origin v0.1.1
```

GitHub builds and tests it on all three systems, then publishes the release.

## Licence

[MIT](LICENSE). Built into `qscan` are [dumbpipe](https://github.com/n0-computer/dumbpipe), which carries the
connection, and [resvg](https://github.com/linebender/resvg), which makes PNGs. `qscan licenses` shows their terms.
