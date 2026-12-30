<img src="assets/icon.svg" width="64" height="64" alt="">

# qScan

Scan a room with an iPhone Pro, tap Send, and your agent has it in the project folder, ready for CAD.
The phone sends straight to your computer (macOS, Linux or Windows) over an encrypted peer-to-peer connection.

## Set up

Get `qscan` from the [latest release](https://github.com/eimexdev/qscan/releases/latest). The same command
installs an update. What it needs is in the archive.

```sh
# macOS (Apple silicon)
curl -fL https://github.com/eimexdev/qscan/releases/latest/download/qscan-macos-arm64.tar.gz | tar xz -C ~/.local/bin

# Linux (x86-64, Ubuntu 22.04 or newer)
curl -fL https://github.com/eimexdev/qscan/releases/latest/download/qscan-linux-x86_64.tar.gz | tar xz -C ~/.local/bin
```

```powershell
# Windows (x64)
Invoke-WebRequest https://github.com/eimexdev/qscan/releases/latest/download/qscan-windows-x86_64.zip -OutFile "$env:TEMP\qscan.zip"
Expand-Archive "$env:TEMP\qscan.zip" "$HOME\.local\bin" -Force
```

The folder has to exist and be on your `PATH`. Then put the app on the phone and connect the two:

```sh
scripts/install-phone    # on a Mac with Xcode: builds the app onto the iPhone that is plugged in
qscan pair               # once; scan the code it shows, or paste the link it copies into the app
```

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
- Between them: [iroh](https://iroh.computer), a library in the app and the `dumbpipe` tool on the computer.
  It connects the two directly when the networks allow and passes encrypted data through a public relay
  when they don't. Nothing is stored on the way.

## Build it

`scripts/install` builds and installs the command on macOS or Linux. It needs
[Blood](https://github.com/anomalyco/blood) 0.0.28; Windows also needs LLVM and the Visual Studio C++ build tools,
and builds with `cd blood; blood build -o ../build/qscan.exe`. The app needs Xcode, and your own
team and bundle identifier in `ios/project.yml` to sign it.

## Check it

```sh
cd blood && blood test
scripts/fake_phone.py build/qscan /tmp/room      # a made-up phone, over a real connection
cd ios && xcodegen && xcodebuild test -project QScan.xcodeproj -scheme QScan -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

In the simulator, New Scan makes a sample room.

## Release it

Set the version in `blood/package.blood` and in `VERSION` in `blood/main.blood`, merge, then:

```sh
git tag v0.1.0 && git push origin v0.1.0
```

GitHub builds and tests it on all three systems, then publishes the release. The archives also hold
[dumbpipe](https://github.com/n0-computer/dumbpipe) and [resvg](https://github.com/linebender/resvg).

## Licence

[MIT](LICENSE). What the archives hold besides: [qscan-licenses.txt](qscan-licenses.txt).
