# Development

## Build and test

```sh
./build.sh            # builds dist/Thermal Guard.app
./build.sh --install  # also copies it to ~/Applications and opens it
swift test            # tests for the alert rules, fan modes, the fan curve and SMC reads
```

## Folders

- `Sources/SMC`: C code that reads and writes SMC keys.
- `Sources/CPUSpeed`: C code that measures the CPU clock speed and reads the macOS speed limit on Intel, and reads the speed steps of the cores from IOReport on Apple silicon.
- `Sources/ThermalGuardCore`: sensors, the macOS heat level, the alert rules and the fan curve.
- `Sources/ThermalGuard`: the app.
- `Sources/tg-helper`: the root helper for fan speed. The app installs it to `/usr/local/libexec/thermal-guard-helper` with a sudoers rule in `/etc/sudoers.d/thermal-guard`.
- `Sources/PortChips`: C code that reads the chips of the USB-C ports and sends them commands, on Intel Macs. Needs root.
- `Sources/tg-probe`: lists SMC keys with their type, size, raw bytes and value. `swift run tg-probe T` lists the temperature keys. `swift run tg-probe -k CHTE CHIE` reads the named keys, also keys that the list leaves out.

## Popover

The popover has four tabs. The app makes the page of each tab 2 seconds after launch and keeps it. So a tab opens in about 20 to 60 ms. If a tab is opened before its page is made, gray blocks show in its place for a moment. A hidden page and a closed popover do not redraw on new readings. A page that is shown again first appears as it was and gets the new readings 30 ms later.

The popover measures the height of its parts only when one of them changes size, for example when the Sensors page gets all sensors after launch. One measurement takes 0.05 to 1.5 ms on an i5-1038NG7. Before 1.2 it measured after each change of `Monitor`, about 10 times per reading. AppKit calls `preferredContentSizeDidChange(for:)` only for presented view controllers, so the app watches the frames of the pages instead. With `--log`, the app prints each measurement and its time.

## Readings and CPU use

Sensor reads, `ps` and the fan helper are on background queues. They never block the popover. The app reads the CPU temperature every 2 seconds. While the popover is closed, it measures the CPU speed, reads the power and reads the fans only every 10 seconds. With the popover closed, the app uses less than 0.5% of one core on an i5-1038NG7, and about 0.3% on an M2 Pro in Low Power Mode.

Every view that watches an `ObservableObject` directly, and not through a `PageRelay`, draws again on each change of that object, also while hidden. `ContentView` and `ErrorFooter` watch `FanController`. In Curve mode the app writes the fan speed on almost every reading, and each write set `lastError` to the same `nil` again. `@Published` sends a change also for the same value. All five pages then drew again about 50 times a minute. The app used about 3.8% of one core with the popover closed and 4 to 5% with it open. Now the app sets `lastError` only when it changes. On an i5-1038NG7 the app then uses about 0.5% with the popover closed. With it open, it uses 0.4 to 0.9%. The menu bar title is also set only when it changes.

While the popover is closed, the pages do not redraw: each page gets the changes of `Monitor` through a `PageRelay`, which holds them back while the page is hidden. The relays start hidden, because `makeAllPages` makes the pages a few seconds after launch while the popover is closed. Before 1.2 the tab bar and the first page redrew on each reading until the popover had been opened and closed once, and the app used about 1% of one core on an M2 Pro.

The Apps tab adds up all processes of an app. For example, Chrome and its helpers count as one app. 100% means that all cores are fully busy. One `ps` reading takes about 200 ms. So the app updates the list only while the Apps tab is open (every 4 seconds). For Python, Node and similar programs, the list shows the script and its folder.

### Questions to Claude

At launch and after each wake, the app checks that Claude Code is installed and logged in. Without Claude Code, the check only looks for the `claude` file. With it, `claude auth status` takes about 0.3 s. The app checks at no other time. When the check passes, each row of the Apps tab has a question mark button. Without Claude Code, the Apps tab looks as before. The question mark button asks Claude what the app or process is. The app sends only the name and the program path.

- The app looks for `claude` in `~/.local/bin`, `~/.claude/local`, `/opt/homebrew/bin` and `/usr/local/bin`. An app opened from the Finder does not get the PATH of the shell.
- Each click runs one `claude -p`. A question takes about 3 to 3.5 s. A `claude` process that the app kept ready took about 2 s. That ready process used 117 MB and about 0.4% of one core while it waited. So the app starts `claude` only on a click.
- The call turns off tools, MCP servers, slash commands, settings and the saved session. A short system prompt replaces the coding prompt of Claude Code. Without these, the start took about 4 s.
- `--effort low` stops the long thinking before the answer. With thinking, the model took about 5 s.
- Claude answers in lines with fixed labels: PURPOSE, OWNER, DISABLING and FIX. The app shows each part under its own label. `--json-schema` gave the same parts but took two model calls and about 2 s more.
- The app saves the answers by program path. A second question about the same program is answered at once.
- The answer for Thermal Guard is written in the app. It needs no Claude.
- The answer is above the list. The list changes with each reading, and an answer below it moved while the user read it.
- The popover shows only the newest answer. Two answers and the list made the popover taller than the screen. The answer stays after the app leaves the list, and it is removed when the popover closes.

### Sleep on the charts

Where the readings stop for more than 30 s, mostly while the Mac sleeps, the charts show stripes and a moon. The temperature line ends there, because there is no reading. The speed line is at 0 there, because the CPU is stopped while the Mac sleeps. Before, both lines went straight and smooth over the time without readings.

### Hidden menu bar item

The popover points at the menu bar item. macOS hides the leftmost menu bar items when the menus of the active app need the room. While the item is hidden, its window is off the screen. The popover then was at the left edge of the screen. Now the popover points at a small empty window below the right part of the menu bar. When macOS shows the item again, the popover moves to the item.

## CPU speed

On Intel, the app measures the clock speed that one CPU core reaches. It uses a short loop that takes about 11 ms and needs no admin rights. A shorter loop reads too low, because an idle core needs time to reach full speed. One reading is noisy. The app shows the highest reading from the last 30 seconds.

100% is the top speed that the CPU reaches when its temperature is below 60°C. The app learns this value by itself and saves it. Until then, 100% is the CPU's top turbo speed (3.8 GHz on an i5-1038NG7). On that CPU the learned value is about 3.3 GHz. The CPU reaches 3.8 GHz only when one core is busy, and other apps keep more cores busy. If macOS sets its own speed limit, the app shows that too.

About This Mac shows 2 GHz. That is the base speed. The CPU can keep this speed with all cores busy for a long time.

### Apple silicon

The loop does not work on Apple silicon. There a core needs about 50 ms to reach its top speed: on an M2 Pro in Low Power Mode, the 11 ms loop read from 1.4 to 2.7 GHz while the top speed was 2.7 GHz.

Instead the app reads what the chip reports. A core runs at one of a few speed steps (17 on the performance cores of an M2 Pro), and macOS counts how long each core spends at each step. The app reads these counts from IOReport, a private macOS library that `powermetrics` and tools like macmon also use (group "CPU Stats", subgroup "CPU Core Performance States"). It reads only the fastest cores, the channels whose names contain `PCPU`: the performance cores, or the super cores of an M5. The speed of each step is in the power manager `pmgr` in the I/O Registry, in keys like `voltage-states5-sram`. The key differs between chips, so the app takes the table that has one speed for each step, and of those the one with the highest top speed. M1 to M3 give the speeds in Hz and M4 and later in kHz.

The app shows the highest step that a performance core used in the last 30 seconds. 100% is the top step, 3.504 GHz on an M2 Pro. The app does not learn the top speed as on Intel, because the chip's table gives it. A reading covers all the time since the reading before, so the 10 s between readings while the popover is closed miss nothing. One reading takes about 1 ms.

When macOS lowers the speed to cool the Mac, the cores do not use the top steps, so the number goes down. In Low Power Mode an M2 Pro stops at 2.724 GHz, so the app shows 78% also when the Mac is cool. When the performance cores have only light work for 30 seconds, macOS can keep them at lower steps, and the number is lower too. The info text says both. When the efficiency cores did more of the work in the last 30 seconds, the app shows the speed of the efficiency cores in light blue, and the chart line is light blue there. More work means a longer busy time, added up over the cores of each kind: macOS counts it with the speed steps. On an M2 Pro with light work, the efficiency cores are busy about 140% and the performance cores 10 to 20%, so the number is light blue most of the time. Then 100% is the top step of the efficiency cores, 2.424 GHz on an M2 Pro. In percent of the performance cores' top speed they would show at most 69%, which would look like a slowdown from heat. The app reads both kinds of cores in the same IOReport sample: the channels whose names contain `ECPU` are the efficiency cores. Their table is the one with as many speeds as their steps that is not the table of the performance cores. A chip without efficiency cores always shows the performance cores, and "--" if they did not run. The drop under heat was not tested on Apple silicon.

## Power

The Power tab shows the power of the CPU, the GPU, the memory, the Neural Engine, the rest of the Mac and the total, in watts. The app reads it together with the speed: every 2 s while the popover is open and every 10 s while it is closed. Each value is the average since the reading before. The power is on its own tab because the Sensors tab with it was taller than the 982 pt screen of a 14-inch MacBook Pro, and a page that is taller than the popover is cut at the bottom.

- **Apple silicon:** the chip counts the energy that each part uses, in the IOReport group "Energy Model". The app reads the channels `CPU Energy`, `GPU Energy`, the ones whose names start with `DRAM` (memory) and those that start with `ANE` (Neural Engine). Each channel has its own unit: `CPU Energy` counts millijoules and `GPU Energy` nanojoules. The app divides the energy by the time since the reading before. macmon reads the same channels. The group has about 200 channels, and the app subscribes only to these few.
- **Total:** the SMC key `PSTR`, the power of the whole Mac. While the Mac charged from a 46 W adapter (`PDTR`), `PSTR` read 6.4 W, so it does not count the power that charges the battery. On battery, `PSTR` read 4.0 to 5.1 W while the battery gave 4.5 to 4.9 W (`PPBR`), and 15.0 W while it gave 15.5 W, so the battery gives 3 to 5% more than the total. The SMC gives the power at one moment. The app reads `PSTR` on each tick, every 2 s also while the popover is closed, and shows the average since the reading before, so the total covers the same time as the chip parts.
- **Rest of the Mac:** the total minus the parts that the chip counts. Apple silicon only. `PSTR` follows a change of load 1 to 2 s later than the chip counts. When a load started, `PSTR` read 5 W while the CPU used 15 W. So the app shows the total as at least the sum of the chip parts, and the rest as at least 0. While the popover is open, each reading has only one `PSTR` sample, so at each step of the stress test one reading of the rest was off by up to 20 W. The app shows the median of the last three readings of the rest, which removes such a reading, and the total as the sum of the chip parts and that rest, so the parts always add up to the total. The real rest changes slowly: on an M2 Pro about 4 W at idle, 7 W under CPU load and 11 W with everything at full load.
- **Intel:** the chip counts its own energy (Intel RAPL), and macOS publishes the counters in the IOReport group "pmtelemetry_cpu", subgroup "msr", also for apps without root. The app reads `MSR_IA32_PKG_ENERGY_STATUS` (the whole chip), `MSR_IA32_PP1_ENERGY_STATUS` (the graphics) and the unit in `MSR_IA32_PKG_POWER_SKU_UNIT` (bits 8 to 12: one count is 1/2^n J, n = 14 on an i5-1038NG7). The counters are 32 bits, so the app takes the difference modulo 2^32. The GPU is the graphics counter, and the CPU is the chip without the graphics. On an i5-1038NG7 with 2 s readings and 8 s loads: at idle the graphics read 0.65 to 0.79 W; a memory copy and a CPU loop left them under 1.1 W; a Metal compute load raised them to 5.9 to 6.2 W while the cores (`PP0`) stayed at 5 W. `MSR_IA32_DDR_ENERGY_STATUS` reads 0 on that Mac. There is no rest of the Mac on Intel: the chip counts only the CPU and the GPU, so the rest would be most of the total.
- **Intel without the counters:** the SMC keys `PCPC` (CPU) and `PCPG` (GPU), as in Stats, or `PC0R`. The i5-1038NG7 has neither `PCPC` nor `PCPG`. `PC0R` went from 12 to 25 W under CPU load and from 15 to 24 W under a GPU load alone, so it is the whole chip with its graphics, and the info text says so. It read 1.5 to 7 W more than the chip's package counter in the same tests. The keys `PZ0G` and `PZ1G` read the same value.
- **Memory on Intel:** `PM0C` read 0.62 to 0.70 W at idle, under a 256 MB memory copy and under a CPU loop, and 0.87 to 1.0 W under the GPU load. It did not follow the memory load, so the app does not show it.

The chip does not tell its maximum power. `AppleCLPC` in the I/O Registry has `~pkg-avg-max-power`, which reads 152 W on an M2 Pro in 16.16 fixed point. That is far above what an M2 Pro uses, so it is not a useful maximum. Each bar is full at the highest power that the app has seen for that part. The app saves these values, and Reset in the Power box forgets them.

### Stress test

The stress test on the Power tab finds the highest power of each part. It has 8 s steps: the CPU, the GPU, the Neural Engine, then all together. Intel Macs have no Neural Engine, so they skip that step. While it runs, the app reads the power every 2 s, also when the popover is closed.

- **CPU:** one thread per core, each computing `sin` in a loop.
- **GPU:** a Metal compute kernel that the app compiles from source when the step starts, and a copy of 64 MB in each command buffer, so the memory is busy too. Each command buffer takes a few milliseconds, so the screen still updates.
- **Neural Engine:** four threads with Vision's image classifier (`VNClassifyImageRequest`) on a 512 x 512 image of noise. On an M2 Pro two threads made the Neural Engine use 1.6 W, the CPU 2.3 W and the memory 0.5 W.

On an M2 Pro in Low Power Mode the test found: CPU 12 W, GPU 17 W, memory 1.3 W, Neural Engine 1.7 W, and a total of 38 W when all ran together. The CPU stayed below 65 °C and the macOS heat level stayed Normal. Without Low Power Mode it found CPU 19.6 W, GPU 17.2 W, Neural Engine 2.0 W and a total of 53 W. Low Power Mode lowers the top speed, so the highest power is lower in it. The Power tab says so while it is on.

The test also finds the Neural Engine's temperature sensors (`NeuralEngineFinder`). On Apple silicon, the app reads all temperature keys on each tick of the CPU, GPU and Neural Engine steps: 243 keys on an M2 Pro, in about 10 ms. A key counts when it gives a temperature, 15 to 130 °C, in every reading from 3 s into the Neural Engine step on, and an "off" value, below 15 °C, in every reading of the CPU and GPU steps. The first 3 s are left out because Vision loads its model then. The app needs at least 2 readings of the Neural Engine step, and the Neural Engine must use at least 0.3 W, or it cannot tell. It saves the keys it finds (`neuralEngineKeys` in the settings), and uses them instead of the keys it knows from the chip name.

On a chip where the app knows no Neural Engine keys, the Neural Engine row on the Sensors tab has a "Find sensor" button in place of the temperature. It runs a shorter search: 4 s with no load, in which the app reads the keys while the Neural Engine is off, then 8 s of the Neural Engine step. The app never starts it by itself. When another app uses the Neural Engine during the 4 s, its keys do not read "off", and the search finds nothing: the row then says "Not found". On an M2 Pro with `--forget-neural-keys`, the button found `Ta0V` and `Ta0W` from 3 readings with no load and 2 with the Neural Engine at 1.95 W. With another process using the Neural Engine, it found nothing. A chip whose Neural Engine sensors give a temperature also while it is off cannot be found this way. On an M2 Pro the test found `Ta0V` and `Ta0W` and no other key, from 2 readings of the Neural Engine step and 8 of the other steps.

The test stops early when the CPU reaches the warning temperature, or when macOS raises the heat level to Raised. On the Intel MacBook Pro that this app was first written on, WindowServer crashed at Raised and High. On that Mac (i5-1038NG7, on battery in Low Power Mode, CPU at 83 °C before the test) the test stopped at Raised 12 s into the CPU step, with the CPU at 27 W. A GPU command buffer of the test takes 13 ms on its Iris Plus Graphics.

### Battery time

The Battery time box on the Power tab shows how long the battery lasts: the energy left divided by the total power. The battery's own chip ("AppleSmartBattery" in the I/O Registry) gives the charge in mAh (`AppleRawCurrentCapacity`, or `CurrentCapacity` on older Intel Macs) and the voltage, and the app multiplies them. The percent is the one that macOS shows (`IOPSCopyPowerSourcesInfo`). On the i5-1038NG7 the battery's chip said 94% (3743 of 3980 mAh) while macOS showed 99%. "At the current use" divides by the average total of the last 2 minutes. On the power adapter the time is for when you unplug the Mac. "At the highest power" divides by the highest total that the app has seen. On battery the box also shows macOS's own estimate (`kIOPSTimeToEmptyKey`, the time that `pmset -g batt` prints). On an M2 Pro it said 1104 minutes while the battery's chip said 624 (`AvgTimeToEmpty`, an average of about one minute), so the app uses the one from macOS. A Mac without a battery has no box.

The battery's own current (`Amperage` and `InstantAmperage`) is not used: on an M2 Pro it changed only once in 16 s while the load went from 4 to 15 W. `PSTR` followed the load within about 1 s.

### Charger

The Charger box on the Power tab is shown on Macs with a battery. It has:

- **Maximum:** the most power that the charger gives at the voltage it uses now, with that voltage and current, from `IOPSCopyExternalPowerAdapterDetails` (`Watts`, `AdapterVoltage` in mV, `Current` in mA). `pmset -g ac` prints the same values. A USB-C power bank on the i5-1038NG7 offered 20 W at 12 V and 1.67 A, and macOS called it "pd charger".
- **Power in:** the SMC key `PDTR`, the power that comes in from the charger. The app averages it like `PSTR`. With the power bank it read 19.7 W.
- **To the battery**, **From the battery** or **Not charging:** From the battery is the SMC key `PPBR`, the power that the battery gives, averaged like `PSTR`. With the 20 W power bank the total was 46.0 W, `PDTR` 19.7 W and `PPBR` 26.2 W. To the battery is `PDTR` minus the total, only while macOS says that the battery charges. Single readings of `PDTR` and `PSTR` are taken at slightly different moments and differed by up to 10 W under a changing load, so the difference alone showed "From the battery 3.7 W" while a 94 W charger was connected and the battery was held at 80% with 0 A. `PPBR` read 0.6 to 0.7 W then, so the app treats less than 1 W as not charging.
- **Charger name:** the "Name" that the charger reports in `IOPSCopyExternalPowerAdapterDetails`, for example "96W USB-C Power Adapter". Not shown when the charger reports none.
- **Held at N%:** while the battery does not charge, the app reads /Library/Preferences/com.apple.powerd.charging.plist, which every user can read. Its "policies" are a keyed archive of `ChargeCtrlPolicy` objects with "reason" (for example "optimizedBatteryCharging"), "soclimit" (percent) and "terminated". The app shows the first policy that has not ended, if the battery is at most 1% below the limit, and turns the reason into words. The battery chip's `ChargerData.NotChargingReason` was 27 at the same time, but its codes are not documented, so the app does not use it.
- **Charge limit:** on Intel the SMC key `BCLM` (ui8) is the percent where the battery stops charging, 100 for no limit. It was 100 on a 2020 MacBook Pro. The helper writes it (`tg-helper charge-limit <percent>`, 50 to 100). The Battery box shows the charge as a bar, with the limit as a marker and its percent. The user drags on the bar to set it, in whole percents from 50%. The app writes the limit only after the user chose one, and writes it again when the SMC has another value, for example after a restart, at most once a minute. Optimized battery charging in macOS is separate and can still hold the battery at 80%. The SMC compares `BCLM` with the percent of the battery's chip (`StateOfCharge` in `BatteryData`, the same as the SMC key `BRSC`), not with the percent that macOS shows. Near full they differ: macOS showed 95% when the chip said 91%. The app shows macOS's percent and converts the limit: the SMC value is the limit divided by macOS's percent over the chip's percent from mAh (`BatteryReading.macOSScale`, 95 / 90.3 = 1.05 here, so a limit of 80% is `BCLM` 76). The ratio was the same, 0.95, at two levels (99% and 95% shown), but lower levels were not checked. The app learns the ratio from each reading below 100% and saves it, because it is not known while macOS shows 100%. With `BCLM` 80 and the chip at 91% the current to the battery went to 0 A within 10 seconds, but `IsCharging` stayed Yes, so the app checks the limit before `IsCharging`. The battery does not go down to the limit; it only stops charging. Whether `BCLM` stays after a restart was not checked.
- **Charge limit on Apple silicon:** Apple silicon has no `BCLM`. Other tools stopped charging with the SMC keys `CH0B`/`CH0C` (write 0x02) or `CHTE` (write 01000000), but on an M2 Pro with macOS 26.7.3 all three were missing (`tg-probe -k`). Reports say that macOS 26.7 and 27 removed them. The only charging key left was `CHIE`, which cuts off the charger (0x08) so that the Mac runs on its battery. The app does not use it: the Mac would then drain its battery while the charger is connected, and when the app quits or crashes with the charger cut off, the battery runs empty. Instead the app sets the charge limit of macOS (26.4 and later), the same setting as in System Settings, Battery. It uses `PowerUISmartChargeClient` in the private framework PowerUI (`MacOSChargeLimit.swift`), which needs no root, so no helper. `availableChargeLimitsWithError:` gave 80, 85, 90, 95 and 100, so the bar snaps to these. `enableMCL:` sets the limit to 80: after `setMCLLimit:error:` 85 and then `enableMCL:`, the limit was 80. So the app turns the limit on first and then sets the percent, and reads it back. `pmset -g battlimit` showed the limit with the reason `manualChargeLimit`. 100 turns the limit off (`disableMCL:`). macOS keeps the limit, so the app does not save it and reads it on each reading (0.2 ms). These calls are private and can change with a macOS update; the app then shows no limit.
- **Power flow animation:** the chevrons on a port row light up one after the other every 0.5 s while power moves. With the Power tab open the app used 3.0% CPU without the animation and 5.3 to 6.4% with a step of 0.3 s; with 0.5 s it used 4.0%.
- **Where the charger is shown:** when the USB-C ports box shows the port of the charger in use, the port row shows the charger's name and the power in, and the Charger box is not shown. The battery's state ("Charging", "Battery gives", "Held at N%", "Full" or "Not charging") is above the bar in the Battery box, with the reason for a hold in its info button.
- **Charger drops:** `IOPSNotificationCreateRunLoopSource` tells the app about each change of the power sources, also short ones. The app reads the power only every 2 to 10 s, so without the notification it would miss drops of a few seconds. `pmset -g log` showed the power bank drop out for 3 s and for 14 s. With 3 or more drops in the last hour, a warning is shown under the charger.

macOS does not let apps choose the direction of the power on a USB-C port. The port chips and the other device agree on it when the cable connects. The USB-C ports box can ask for a change, see below.

### USB devices

The USB devices box on the Power tab lists the USB devices that are connected, also behind hubs and dongles. The app reads them from the I/O Registry (class `IOUSBHostDevice`) without root, every 4 s while the Power tab is open. It leaves out built-in devices (`USBPortType` 2: on a T2 Mac the camera, the keyboard, the Touch Bar) and hubs (`bDeviceClass` 9). `USBPortType` 1 is a device that is part of a hub or dongle, such as its network adapter, and the box says "Part of the hub". The power is `UsbPowerSinkAllocation` in mA at 5 V, which System Information shows as "Power Allocated": 2.5 W for an AirPods charging case and 1.44 W for the network adapter of a dongle. A USB stick on the same dongle had no value. macOS shows the devices of a dongle twice, once on its USB 2 hub and once on its USB 3 hub, but each device is only on one of them. `system_profiler SPUSBDataType` prints nothing on macOS 26; `SPUSBHostDataType` lists the devices.

Each port of a USB controller has `UsbCPortNumber`, the number of its USB-C socket. The app walks up the I/O Registry from a device to that port, so it knows the socket of each device, also behind a hub. The USB-C ports box lists the devices under their port, and the USB devices box has only the devices that are not under a port: on Apple silicon, where there is no USB-C ports box, and when macOS does not give the socket. A port without a contract or USB-C current shows the power that macOS set aside for its devices. An AirPods case directly on a port got 5 W (1000 mA), and the port had no contract.

The port chips have no socket number. Each Thunderbolt controller (`IOThunderboltSwitchType4`) has two port chips under its `AppleHPMIECS`, and its ports (`IOThunderboltPort`) have a "Socket ID". Sorted by port number, the sockets come in the same order as the chips: on an i5-1038NG7 the first controller had sockets 2 and 1, and the second 4 and 3. With the AirPods case on chip 1, the case was on USB port HS01, whose `UsbCPortNumber` is 2. So the app shows chip 1 as port 2. The other chips were not checked with a device. System Information lists the same sockets as "Receptacle".

### USB-C ports

The USB-C ports box on the Power tab shows each port with a device, which way the power goes, how much, and a button that asks the device to change the direction. It is only on Intel Macs. For the port that charges the Mac the power is `PDTR`, the power that comes in. For a device that the Mac powers the Mac cannot measure the power, so the row shows the most that the contract allows ("up to"): the voltage of the chosen option times the current of the request, from register 0x35 (4 bytes of the request, then 4 bytes of the chosen option). The power options of the device are in the info button of the row. A device without a contract has the USB-C current instead (register 0x3F, bits 2 and 3: 1.5 A or 3 A at 5 V).

The Mac takes power from one charger at a time, the one with the most power. With a 20 W power bank on port 4 and a weaker charger without Power Delivery on port 2, macOS used the power bank (`pmset -g ac`: 20 W, 12 V), and port 2 had power present but no contract. The I/O Registry gave 7.1 W as the most power of port 2 (`PortControllerMaxPower`). The box shows the port whose most power is nearest to the charger that macOS reports as the one in use, and the others as "charger not in use".

Each USB-C port of a Thunderbolt 3 Intel Mac has a chip, an Apple CD3217 (Device ID 0xCD3217 in the I/O Registry), which is based on the TI TPS6598x. macOS has a private plugin for these chips, AppleHPMLib, in `AppleHPM.kext`. ThunderboltPatcher (github.com/osy/ThunderboltPatcher, Apache 2.0) uses it, and `Sources/PortChips/AppleHPMLib.h` is from there. Opening the plugin needs root: as a normal user it fails with 0xe00002be. So the helper reads the chips (`tg-helper ports`) and sends the commands (`tg-helper power <port> give|take`).

The registers and commands are from the TI TPS65982 host interface manual:

- Register 0x1A (Status), byte 0: bit 0 plug present, bits 1 to 3 the connection (6 and 7: a device; 4: a cable with no device), bit 5 the power role (1: the Mac gives power), bit 6 the data role.
- Register 0x3F (Power Status), byte 0: bit 0 power connected, bits 2 and 3 the current (3: a USB Power Delivery contract).
- The commands `SWSr` (swap to source, the Mac gives power) and `SWSk` (swap to sink, the Mac takes power). The result is in register 0x09: 0 is success and 3 is rejected. AppleHPM refuses commands that it does not know with 0xe00002c6.

- Register 0x30 (received source capabilities): the power options that the other device offers. Byte 0 has the count in bits 0 to 2, then 4 bytes for each option, low byte first, in the layout of the USB Power Delivery specification. The power bank offered 5 V 2.4 A, 9 V 2.22 A, 12 V 1.67 A and 3.3 to 11 V 2 A.

The first power option of a device has a "dual-role power" bit (bit 29). A device without it cannot swap and must refuse every swap. The power bank does not set it. The box shows "This device cannot change the direction" for such a device. The button is shown only for a device whose first power option has the bit. A device that takes power from the Mac has the bit in the first option that it takes, in register 0x31 (received sink capabilities). An iPhone took 5 V 2.55 A, 4.75 to 15.75 V 28.5 W and 4.75 to 15.75 V 2.55 A, without the bit. Register 0x31 was empty while the iPhone had no Power Delivery contract, and filled after it was plugged in again. Until a device sent its options, it has no button. The command `GSrC`, which asks the device for the options that it offers, returned 4 for the iPhone and timed out (0xe00002d6) on the power bank's port. After the timeout the power bank stopped giving power until its cable was plugged in again. So the app does not use it. Do not send other commands to a port with a device without checking the port afterwards. When a swap fails, the message stays under the port until the device is unplugged. The Mac itself sets the bit in the options it offers (register 0x32).

The helper sends a command only to a port with a device that has a Power Delivery contract and did not say that it cannot swap, and waits up to 3 s for the new role. On an i5-1038NG7 with a 20 W USB-C power bank on port 4, `SWSk` (the Mac already took power) returned 0 and changed nothing, and `SWSr` returned 3: the power bank refused, and the Mac kept charging. A swap with a device that accepts it was not tested.

The role at the moment the cable connects is a separate setting of the chip. A Mac that offered only to give power at that moment would make a dual-role device take power, without a swap. In TI's layout it is in register 0x28, byte 0, bits 0 and 1. Apple's register 0x28 is 64 bytes, not 8, and byte 0 is 0x03 on all ports, which means "port off" in TI's layout. So Apple's layout is different, and the app does not write it.

The box shows the ports with the numbers that macOS uses (see USB devices above). The helper's commands use the chip numbers.

## Alerts

| Alert | Condition | Actions |
|---|---|---|
| Warning | The CPU is at 90°C or more for 5 s, or the macOS heat level is High. | It shows a notification, plays the warning sound once and bounces the dock icon. |
| Critical | The CPU is at 98°C or more for 5 s, or the macOS heat level is Maximum. | It shows a notification, plays the critical sound once and opens the popover. |

While an alert lasts, the app repeats it every 3 minutes. While the alert sound plays, the menu bar item blinks. "Fans to max at" keeps the fans at max until the alert ends. The app stores all temperatures in °C and converts them only for display.

## macOS heat level

The heat level says how hot macOS thinks the Mac is. Apple calls it "thermal pressure", and crash reports record it as `thermalPressureLevel`. The level is a warning, not a measured slowdown. The CPU speed shows the actual slowdown.

| Heat level | Name in crash reports | Meaning |
|---|---|---|
| Normal | nominal | The Mac is not hot. |
| Raised | moderate | The Mac is warmer than normal. macOS may start to lower the CPU speed. |
| High | heavy | macOS lowers the CPU speed to cool the Mac. |
| Maximum | trapping | macOS lowers the CPU speed a lot to cool the Mac. |
| Overheated | sleeping | macOS puts the Mac to sleep to cool it. |

## Fan curve

The curve has 4 points. Between two points the speed is a straight line. 0% is the lowest speed of each fan and 100% the highest. Ramp up is the time from the lowest to the highest speed, 4 s by default. Ramp down is the time back, 20 s by default. The app calls the helper only when the speed of a fan changes by 50 rpm or more. When the app quits, it sets the fans to Auto. This also happens on `kill`. On launch, the app sets the saved mode again.

When the lid closes and before the Mac sleeps, the app also sets the fans to Auto. macOS turns the display off at once when the lid closes, but sleep starts later, on an i5-1038NG7 about 15 s later. So the app listens for the lid message of `IOPMrootDomain` and for the sleep notification. During sleep a Mac wakes for short times with the lid closed, and the SMC would keep a manual speed then. The app does not change the fans until the lid is open and the Mac is fully awake. Then it sets the saved mode again. When the lid opens before the sleep has started, macOS may send no wake notification. So while the fans are on Auto for this reason, the app also reads the lid and the display on each reading, and sets the saved mode again when the lid is open and the display is on. With an external display in use, a closed lid does not put the Mac to sleep, and the fans keep their mode.

"Fans to Auto when" in Settings has three options. The options name what the Mac does, not the lid, because a closed lid with another display in use is normal use. With "Never", the app does none of this: the fans keep their mode, and during sleep the SMC keeps the last speed. With "Mac sleeps", the fans go to Auto from the lid message or the sleep notification until the Mac is fully awake. With "Screen locks", the default, a locked screen and a switch to another user do this too. The app gets `com.apple.screenIsLocked` and `com.apple.screenIsUnlocked`, and it reads `CGSSessionScreenIsLocked` after a wake. So after the lid opens, the fans stay on Auto until the user has logged in. A "Fans to max at" alert does not change the fans during this time.

## Fan helper

macOS does not let normal apps change the fan speed. "Allow fan control" in Settings asks for the admin password once and installs a helper with admin rights. The helper can set the fans to Auto, set them to Max, set a speed for one fan, check that it works, read the USB-C port chips, and ask a port to change the power direction. It can do nothing else. The USB-C ports box on the Power tab uses the same helper. When the installed helper has an older version than the app (`tg-helper version`, `helperVersion` in `UsbPorts.swift`), the box shows "Update helper", which installs it again. The app does not compare the files, because each build gives a different file.

- The helper is `/usr/local/libexec/thermal-guard-helper`.
- From helper version 8, the app keeps one helper open with `sudo -n <helper> serve` (`HelperSession`). The app sends it one fan command per line, and the helper answers each with one line. `serve` takes only `auto`, `max` and `set`. In Curve mode the app writes the fans about 50 times a minute. Before, each write started `sudo` and the helper, and each start took about 2.5 ms of CPU. With an older helper, or when the open helper stops working, the app starts the helper for each command as before. The Fans section then shows "Update helper".
- The rule in `/etc/sudoers.d/thermal-guard` lets the app use the helper without a password.
- If the app crashes, the fans keep their last speed. They change again when the app starts or the Mac restarts.
- "Stop allowing fan control" removes both files. If the app is already gone, remove them with:

```sh
sudo rm /usr/local/libexec/thermal-guard-helper /etc/sudoers.d/thermal-guard
```

`defaults delete com.vkuikka.thermalguard` removes the settings of the app.

## Open at login

A new install opens at login. On the first launch from /Applications or ~/Applications, if the app has no saved settings, it turns Open at login on. macOS then shows a notification that it added a login item. An install with settings from an older version keeps its setting, because the user may have turned it off. A copy in another folder, such as `dist/`, does not turn it on. After `defaults delete com.vkuikka.thermalguard`, the next launch counts as a new install. With `--log`, the app prints whether Open at login is on.

## Apple silicon

The SMC of a Mac with Apple silicon has other temperature keys than an Intel Mac, and they differ between chips. Apple does not say what a key measures. The names in the app are from three tables that other people made, and from tests on an M2 Pro:

- Asahi Linux, the Linux port for Apple silicon. Its device tree files `arch/arm64/boot/dts/apple/hwmon-*.dtsi` name a few keys. License GPL-2.0 or MIT.
- Stats (github.com/exelban/stats), `Modules/Sensors/values.swift`. License MIT.
- iSMC (github.com/dkorunic/iSMC), `src/temp.txt`. It has about 2000 keys for M1 to M6, from SMC dumps of many Macs. License GPL-3.0, so the app does not copy the table. The app uses it only to check the names.

There are many sensors for each part. The app shows the hottest one of each group (`SMCReader.groupKeys`):

| Sensor | SMC keys | Checked on an M2 Pro |
|---|---|---|
| Performance cores | float keys that start with `Tp` | yes |
| Efficiency cores | float keys that start with `Te` | yes |
| CPU | the keys of both groups above | yes |
| GPU | float keys that start with `Tg` | yes |
| Heatsink | float keys that start with `Th0` | rises with load |
| Memory | M1: `Tm02`, `Tm06`, `Tm08`, `Tm09`. M4: `Tm0p`, `Tm1p`, `Tm2p` | no keys on an M2 Pro |

The tests on the M2 Pro:

- With 8 busy threads, all 54 `Tp` keys went from below 10 to 35 to 51 °C. With threads on the efficiency cores only (`taskpolicy -b`), they stayed below 10.
- With a Metal compute load, the `Tg` keys went from 38 to 51 °C and dropped again within a few seconds after the load. The `Th0` keys went from 34 to 39 °C.
- Writing 18 GB raised `TH0a` and `TH0x` from 27.6 to 30.1 °C. `Ts0P` stayed at 27.1 °C, so it is not the SSD controller that iSMC names. The app keeps the Intel name, palm rest.

The tables agree on the prefixes for M1 to M6, with two exceptions. On the M1, `Tp09` and `Tp0T` are on the efficiency cores (Stats and iSMC). Memory keys are only on the M1 and the M4 (Stats and iSMC). On the M5 the `Tm` keys are on cores. On the M5 and M6, `Tp` covers the super cores and some performance cores. Stats lists `Tf` keys for the performance cores and the GPU of the M3. iSMC and smctemp (github.com/narugit/smctemp) use `Tp` and `Tg` there, and iSMC calls the `Tf` keys the chip's fabric. On the M2 Pro, `Tf06`, `Tf16` and `Tf26` read 88 to 97 at idle and are not temperatures. So the app uses `Tp` and `Tg` on the M3.

To look for memory and Neural Engine sensors on the M2 Pro, all 243 temperature keys were logged during 35 s of memory copying in four threads, 35 s of Vision's image classifier on the Neural Engine, and 35 s of CPU work. No key rose more under memory copying than under CPU work. `TMVR`, which iSMC calls the memory voltage regulator, rose less than 1 °C. `Ta0V` and `Ta0W` turned on only with the Neural Engine. `TCMz` jumped to 256 and 260 now and then, so it is not a plain temperature.

The label of the fastest cores is the name that macOS gives them (`hw.perflevel0.name`): "Performance" on M1 to M4.

The speed steps of the cores do not need a list for each chip (see "CPU speed").

The app lists the SMC keys once, at launch. On an M2 Pro there are about 2200 keys, and this takes about 0.4 s. A core that is off gives 0 or a value below 10 °C, so the app counts only readings from 15 °C. So the CPU temperature is the hottest core that is on. On an idle M2 Pro it changes between about 42 °C, when only the efficiency cores are on, and 50 °C. The alerts and the fan curve use this temperature. When all performance cores are off, the Sensors tab shows "Off" for them.

Single keys (`appleSiliconSensors`):

| Key | Name | Source |
|---|---|---|
| `TH0a` | SSD | Intel name. Rose when writing to the SSD. |
| `TW0P` | Wi-Fi | Asahi, Stats, iSMC |
| `TB0T` | Battery | Asahi, iSMC |
| `Ts0P` | Palm rest | Intel name. Did not change when writing to the SSD. |
| `TaLP`, `TaRF` | Airflow left and right | Stats, iSMC |
| `Ta0V`, `Ta0W` | Neural Engine | Not in any table. On an M2 Pro they read 32 to 45 °C only while Vision's image classifier ran on the Neural Engine, and gave the "off" values 0 and 9.5 at other times, also under CPU load and memory copying. The app uses them on M2 chips, and on other chips when the stress test finds keys that behave the same way. |
| `TCHP` | Charger | Asahi ("Charge Regulator Temp"). iSMC calls it a heatpipe. While charging it read 37.5 to 38.9 °C, and 29.6 to 32 °C on battery. |
| `TPDX` | Power delivery chips | iSMC ("Power Delivery IC Max"). Not checked. |
| `TaLT`, `TaRT` | Thunderbolt left and right | iSMC. While charging from the left side, `TaLT` rose about 4 °C and `TaRT` about 1 °C. |
| `TAOL` | Ambient air | iSMC ("Ambient Outside Lid"). The lowest key on an M2 Pro. Not checked. |

The Sensors tab shows the heatsink, the power delivery chips, the Thunderbolt keys and the ambient air under "More sensors". Its info text says that the names may be wrong.

The fans have the same keys as on Intel, and the helper writes `F0Md` and `F0Tg` as on Intel. On an M2 Pro, `F0Md` is 3 while macOS controls the fan, and the fans stop at low temperatures. There `tg-helper max` set both fans to about their max speed within 8 s. `tg-helper auto` writes 0, and macOS then sets 3 again by itself.

`swift run tg-probe T` lists all temperature keys with their values. It works on both kinds of Mac.

### All Sensors window

You open the All Sensors window by Option-clicking the menu bar icon. It is not in the popover, because the values in it are for people who want to see every sensor. While it is open, the app reads all of them every 2 s. On an M2 Pro the app then uses 2% of one core, and after the window closes 0.37% again.

- **Sensors with names from macOS:** on Apple silicon the SMC also publishes temperature sensors as HID services, with names of their own, such as "PMU tdie1", "PMU tdev3", "NAND CH0 temp" and "gas gauge battery". These are Apple's names. The app reads them with the private IOKit functions `IOHIDEventSystemClientCreate` and `IOHIDServiceClientCopyEvent`, as other sensor tools do. Each has a `LocationID`, a number that holds four characters, such as `TP1b`. These are not SMC keys: none of them is in the SMC. An M2 Pro has 63. Two chips there have sensors with the same names and codes but other values, so the window adds " (2)" to the second. No property in the I/O Registry tells the two apart. "PMU tcal" reads 51.85 all the time, so it is probably a calibration value. The same HID system also lists current and voltage sensors, but on an M2 Pro every voltage read about 16,200 and most currents 0 or -1, so the window leaves them out.
- **SMC keys:** every key whose first letter is T (temperature), P (power), V (voltage) or I (current), and the fan speeds, with the value that the SMC gives: 461 keys on an M2 Pro. Apple does not name them. The window shows which row of the app uses each key.

## CPU use of the speed reading

On Intel, the CPU speed reading keeps one core busy for about 11 ms every 2 seconds while the popover is open, and every 10 seconds while it is closed. On Apple silicon one reading takes about 1 ms.

## Options for testing

Print each reading, each fan speed that the curve sets and each change of the popover size:

```sh
~/Applications/"Thermal Guard.app"/Contents/MacOS/ThermalGuard --log
```

Test the alerts without heating the Mac:

```sh
open -n ~/Applications/"Thermal Guard.app" --args --simulate-cpu 99
open -n ~/Applications/"Thermal Guard.app" --args --test-alert   # plays the warning alert after 2 s
```

Test the light blue speed of the efficiency cores on a Mac whose performance cores always have some work. From 20 s after launch the app ignores the performance cores, so 30 s later the speed turns light blue:

```sh
~/Applications/"Thermal Guard.app"/Contents/MacOS/ThermalGuard --simulate-efficiency-cores 20 --tab Status
```

Measure the tab switch times. For each switch it prints the time until the screen changes and the time until the page is shown:

```sh
~/Applications/"Thermal Guard.app"/Contents/MacOS/ThermalGuard --bench-tabs
```

| Option | Effect |
|---|---|
| `--tab Sensors` | Opens the popover on that tab. |
| `--open-later Sensors` | Opens the popover 5 s after launch, when the pages are made, and then opens that tab. |
| `--slow-skeleton` | Shows the gray blocks of a new page for 5 s. Use it with `--no-prebuild`. |
| `--no-prebuild` | Does not make the pages after launch. |
| `--preview-curve` | Shows the fan curve chart in every fan mode. |
| `--demo` | Shows made-up readings, for screenshots. |
| `--demo-sleep` | With `--demo`: the made-up readings have a sleep from 5 to 2 minutes ago. |
| `--stress-test` | Starts the stress test 3 s after launch. With `--log`, the app prints the Neural Engine keys that the test found. |
| `--test-sleep` | Acts as if the Mac goes to sleep 6 s after launch and wakes 14 s after launch. With `--log`, the app prints both. |
| `--test-lost-wake` | Acts as if the Mac starts to sleep 6 s after launch and the lid opens 14 s after launch, with no wake notification. |
| `--test-lid-sleep` | Acts as a real lid close: the sleep notification comes while the app handles the lid message. The lid opens 14 s after launch, with no wake notification. |
| `--simulate-from 10` | With `--simulate-cpu`: the simulated temperature starts 10 s after launch. With `--open-later Status`, the warning then starts while the popover is open. |
| `--test-lock` | Acts as if the screen locks 6 s after launch and unlocks 14 s after launch. |
| `--test-lid` | Acts as if the lid closes 6 s after launch and opens 14 s after launch. With `--log`, the app prints both. |
| `--ask-claude` | Asks Claude about the top app 4 s after launch. Use it with `--tab Apps`. |
| `--ask-claude-siri` | With `--ask-claude`: asks about the Siri process `assistantd` and prints the time until the answer. |
| `--ask-claude-close` | With `--ask-claude`: closes the popover 16 s after launch and prints the number of answers before and after. |
| `--test-hidden-item` | Fills the menu bar with other items. macOS then hides the item of the app. The test opens the popover, removes the other items and prints where the item and the popover are. |
| `--all-sensors` | Opens the All Sensors window at launch. |
| `--forget-neural-keys` | Deletes the saved Neural Engine keys and ignores the keys known from the chip name, so the Sensors tab shows the "Find sensor" button as on a chip that no table covers. |
| `--test-banner <folder>` | Checks the alert banner at the top of the popover. Quit the installed app first. The test changes the simulated temperature and the macOS heat level, opens and closes the popover and switches tabs, with no sounds and no fan changes. At each step it saves a screen image to the folder and prints the heights of the window, the tab bar and the page. It needs Screen Recording permission for the terminal. `BANNER_TABS=Sensors,Power` limits the tabs. `BANNER_ONLY_CRITICAL=1` repeats only the popover that Critical opens. `BANNER_PLAIN_OPEN=1` opens each tab with and without the banner. A correct step has the page at y=0 with the height of its area, and the content is the tab bar plus the page. The test found that the Sensors page opened with only the CPU sensor for a moment: a reading with the popover closed has only that one. With the banner it made the popover too small for a moment and cut off the page. Now such a reading keeps the other sensors of the last full reading. |

## Screenshots

The images in `docs/images` use `--demo`. Demo mode shows made-up readings, apps and a fan curve. It does not read the sensors, change the fans, change the login item, send alerts or learn the CPU speed. The readings have the sensors and power parts of the kind of Mac the app runs on, so the images taken on Apple silicon show the core groups, the Neural Engine and the power of each part of the chip. Open at login shows on, as in a new install.

The app still saves settings that you change in demo mode. To keep your own settings apart, copy the app and give the copy its own bundle ID:

```sh
cp -R dist/"Thermal Guard.app" /tmp/Demo.app
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.vkuikka.thermalguard.demo" /tmp/Demo.app/Contents/Info.plist
codesign -f -s - /tmp/Demo.app
open -n /tmp/Demo.app --args --demo --tab Status -fanMode Curve -chartRange 3600 -AppleLocale en_US
```

`-fanMode` and `-chartRange` set a setting for this launch only. `-AppleLocale en_US` shows the times and numbers in the US format, for example "2:41PM" and "2,300 rpm".

The images were taken on an M2 Pro in dark mode. For each tab:

1. Open the demo copy on that tab, as above.
2. Click the selected tab. The app is then active: the selected tab is blue and the background is darker, as when you open the app from the menu bar.
3. Run `screencapture -o -W docs/images/<tab>.png` and click the popover. This saves only the popover window, without its shadow. The area outside its rounded shape is transparent and the inside is opaque, so the image looks the same on the light and dark pages of GitHub. A normal screenshot also has the desktop behind the corners.

The README shows all four images in one row, 195 pixels wide, so they take little space. A click on an image opens it at full size.

## Logo

`scripts/logo.swift` draws the app icon and the banner of the README. `build.sh` draws the app icon with it, and draws it again only when the script changes. The banner is a file in the repo, because GitHub shows it. To draw the banner again:

```sh
swiftc -O scripts/logo.swift -o /tmp/logo
/tmp/logo banner docs/images/banner.png
```

The dock icon that shows the temperature while the app is open is drawn by `DockIcon.swift`.

## Release

`scripts/release.sh` publishes the version in the file `VERSION`. First it checks that all changes are committed and pushed, and that the release does not exist yet. Then it:

1. runs `./build.sh --release`. This builds the app with code for Intel and Apple silicon, signs it with the Developer ID certificate in the keychain, sends it to Apple for notarization and makes `dist/ThermalGuard-<version>.zip`.
2. makes the GitHub release `v<version>` with the zip.
3. writes `scripts/thermal-guard.rb` with the new version and sha256 to `Casks/thermal-guard.rb` in the tap repo `vkuikka/homebrew-tap`, and pushes it.

Users then install the app with `brew install --cask vkuikka/tap/thermal-guard`.

### Setup on a new Mac

The Mac needs Xcode, `gh` logged in to GitHub, and these two things:

- **The Developer ID certificate** "Developer ID Application: VILLE KUIKKA (6NLK95X5V5)". It expires on 5 January 2028. Apps signed before that keep opening after it. To make a new one, make a certificate signing request with `openssl req`. Upload it at developer.apple.com under Certificates. Then import the downloaded .cer and the private key with `security import`. Only the Account Holder can do this, and Xcode may refuse it even then. On the Mac that has the certificate, open Keychain Access, select "Developer ID Application" under My Certificates, and export it as a .p12 file with a password. Open the file on the new Mac.
- **The notarytool profile `thermal-guard`.** It uses an App Store Connect API key and needs no Apple ID or password. Make the key in App Store Connect, under Users and Access, Integrations, Team Keys, with the Developer role. Download the .p8 file, which can be downloaded only once. Then:

  ```sh
  xcrun notarytool store-credentials thermal-guard --key <AuthKey_XXXX.p8> --key-id <key ID> --issuer <issuer ID>
  ```
