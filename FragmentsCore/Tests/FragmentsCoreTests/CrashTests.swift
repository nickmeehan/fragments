import Foundation
import Testing

@testable import FragmentsCore

@Suite struct CrashTests {
    private let bundleID = "tech.meehan.fragments"
    private let launch = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    private let sent = Date(timeIntervalSince1970: 1_797_000_000.125)

    private func event(_ crash: Crash) throws -> (body: String, event: [String: Any]) {
        let request = Usage.crash(crash).request(
            key: "phc_test", launch: launch, version: "0.15.0", system: "15.3.0", at: sent)
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["created_at"] as? String == "2026-12-11T14:40:00.125Z")
        let batch = try #require(body["batch"] as? [[String: Any]])
        return (String(decoding: data, as: UTF8.self), try #require(batch.first))
    }

    @Test func aReportBecomesTheCrashItDescribes() throws {
        let crash = try #require(Crash(report: Fixture.trap, bundleID: bundleID))
        #expect(crash.type == "EXC_BREAKPOINT")
        #expect(crash.value == "SIGTRAP")
        #expect(crash.mechanism == "signal")
        #expect(crash.version == "0.14.0")
        #expect(crash.system == "15.2")
        #expect(abs((crash.time?.timeIntervalSince1970 ?? 0) - 1_797_790_530.8473) < 0.0001)
        #expect(
            crash.frames.map(\.symbol) == [
                "FragmentStore.load(_:)", "AppModel.handle(_:)", "-[NSApplication sendEvent:]", "main", "start",
            ])
        #expect(crash.frames.map(\.inApp) == [true, true, false, true, false])
        let top = try #require(crash.frames.first)
        #expect(top.image == "Fragments")
        #expect(top.address == 4_305_601_492)
        #expect(top.imageAddress == 4_305_420_288)
        #expect(top.symbolAddress == 4_305_601_492 - 312)
        #expect(crash.images.map(\.name) == ["Fragments", "AppKit", "dyld"])
        #expect(crash.images.first?.uuid == "8e1c9a40-2f3b-3c55-9d0e-6a7b8c9d0e1f")
    }

    @Test func anUncaughtExceptionIsNamedAndKeepsWhereItWasThrown() throws {
        let crash = try #require(Crash(report: Fixture.exception, bundleID: bundleID))
        #expect(crash.type == "NSInvalidArgumentException")
        #expect(crash.value == "SIGABRT")
        #expect(crash.mechanism == "nsexception")
        #expect(
            crash.frames.map(\.symbol) == [
                "__exceptionPreprocess", "objc_exception_throw", "PanelController.handle(_:)",
            ])
        #expect(crash.frames.map(\.inApp) == [false, false, true])
    }

    @Test func onlyThisAppsCrashesAreRead() {
        #expect(Crash(report: Fixture.trap, bundleID: "com.example.other") == nil)
        #expect(
            Crash(
                report: Fixture.trap.replacingOccurrences(of: #""bug_type":"309""#, with: #""bug_type":"288""#),
                bundleID: bundleID) == nil)
        #expect(Crash(report: "not a report", bundleID: bundleID) == nil)
        #expect(Crash(report: "{}\n{}", bundleID: bundleID) == nil)
    }

    @Test func aDeepStackKeepsTheFramesNearestTheCrash() throws {
        let frame = #"{"imageOffset":4096,"symbol":"recurse()","symbolLocation":8,"imageIndex":0}"#
        let deep = Fixture.trap.replacingOccurrences(
            of: #""frames":[{"imageOffset":181204"#,
            with: #""frames":["# + Array(repeating: frame, count: 150).joined(separator: ",")
                + #",{"imageOffset":181204"#)
        let crash = try #require(Crash(report: deep, bundleID: bundleID))
        #expect(crash.frames.count == Crash.frameLimit)
        #expect(crash.frames.allSatisfy { $0.symbol == "recurse()" })
    }

    @Test func aCrashIsSentAsAnExceptionAtItsOwnVersionAndTime() throws {
        let (_, event) = try event(try #require(Crash(report: Fixture.trap, bundleID: bundleID)))
        #expect(event["event"] as? String == "$exception")
        #expect(event["timestamp"] as? String == "2026-12-20T18:15:30.847Z")
        #expect(event["distinct_id"] as? String == "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        let properties = try #require(event["properties"] as? [String: Any])
        #expect(
            Set(properties.keys) == [
                "$app_version", "$os", "$os_version", "$geoip_disable", "$exception_level", "$exception_list",
                "$debug_images",
            ])
        #expect(properties["$app_version"] as? String == "0.14.0")
        #expect(properties["$os_version"] as? String == "15.2")
        #expect(properties["$exception_level"] as? String == "fatal")
        let exception = try #require((properties["$exception_list"] as? [[String: Any]])?.first)
        #expect(exception["type"] as? String == "EXC_BREAKPOINT")
        #expect(exception["value"] as? String == "SIGTRAP")
        let mechanism = try #require(exception["mechanism"] as? [String: Any])
        #expect(mechanism["type"] as? String == "signal")
        #expect(mechanism["handled"] as? Bool == false)
        #expect(mechanism["synthetic"] as? Bool == false)
        let stack = try #require(exception["stacktrace"] as? [String: Any])
        #expect(stack["type"] as? String == "raw")
        let frames = try #require(stack["frames"] as? [[String: Any]])
        #expect(
            frames.map { $0["function"] as? String } == [
                "start", "main", "-[NSApplication sendEvent:]", "AppModel.handle(_:)", "FragmentStore.load(_:)",
            ])
        let site = try #require(frames.last)
        #expect(
            Set(site.keys) == [
                "platform", "instruction_addr", "in_app", "module", "image_addr", "function", "symbol_addr",
            ])
        #expect(site["platform"] as? String == "apple")
        #expect(site["instruction_addr"] as? String == "0x0000000100a243d4")
        #expect(site["image_addr"] as? String == "0x00000001009f8000")
        #expect(site["symbol_addr"] as? String == "0x0000000100a2429c")
        #expect(site["module"] as? String == "Fragments")
        #expect(site["in_app"] as? Bool == true)
        #expect(frames.first?["in_app"] as? Bool == false)
        let images = try #require(properties["$debug_images"] as? [[String: Any]])
        #expect(images.map { $0["code_file"] as? String } == ["Fragments", "AppKit", "dyld"])
        let app = try #require(images.first)
        #expect(Set(app.keys) == ["type", "code_file", "debug_id", "image_addr", "image_size", "arch"])
        #expect(app["type"] as? String == "macho")
        #expect(app["debug_id"] as? String == "8e1c9a40-2f3b-3c55-9d0e-6a7b8c9d0e1f")
        #expect(app["image_addr"] as? String == "0x00000001009f8000")
        #expect(app["image_size"] as? Int == 622_592)
        #expect(app["arch"] as? String == "arm64")
    }

    @Test func nothingThatCouldSayWhoseMacItWasIsSent() throws {
        for report in [Fixture.trap, Fixture.exception] {
            let (body, _) = try event(try #require(Crash(report: report, bundleID: bundleID)))
            for kept in [
                "9F8E7D6C", "A1B2C3D4-0000", "0D1E2F3A", "3B0F2C8E", "/Users", "\\/Users", "USER", "nick",
                ".fragments", "Fatal error", "reason", "NSNull", "Mac14,2", "com.apple.main-thread", "launchd",
            ] {
                #expect(!body.contains(kept), "sent \(kept)")
            }
        }
    }

    @Test func macOSTimesAddressesAndExceptionNotesRead() throws {
        let precise = try #require(Crash.date("2026-12-20 10:15:30.8473 -0800"))
        #expect(abs(precise.timeIntervalSince1970 - 1_797_790_530.8473) < 0.0001)
        #expect(Crash.date("2026-12-20 10:15:30 -0800") == Date(timeIntervalSince1970: 1_797_790_530))
        #expect(Crash.date("yesterday") == nil)
        #expect(Crash.hex(0) == "0x0000000000000000")
        #expect(Crash.hex(4_305_601_492) == "0x0000000100a243d4")
        #expect(Crash.thrown(in: ["libsystem_c.dylib": ["abort() called"]]) == nil)
        #expect(
            Crash.thrown(in: ["CoreFoundation": ["*** Terminating app due to uncaught exception 'Odd', reason: 'x'"]])
                == "Odd")
    }

    @Test func aLaunchSendsOnlyNewReportsOfThisApp() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "crash-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let looked = Date(timeIntervalSince1970: 1_797_700_000)
        func write(_ name: String, _ text: String, at date: Date) throws {
            let file = folder.appending(path: name)
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        try write("Fragments-2026-12-18-090000.ips", Fixture.trap, at: looked.addingTimeInterval(-60))
        try write("Fragments-2026-12-21-090000.ips", Fixture.exception, at: looked.addingTimeInterval(7200))
        try write("Fragments-2026-12-20-101531.ips", Fixture.trap, at: looked.addingTimeInterval(3600))
        try write(
            "Other-2026-12-20-101531.ips", Fixture.trap.replacingOccurrences(of: bundleID, with: "com.example.other"),
            at: looked.addingTimeInterval(3600))
        try write("Fragments-2026-12-20-101531.txt", Fixture.trap, at: looked.addingTimeInterval(3600))
        try write(
            "Fragments-2026-12-20-111531.ips",
            Fixture.trap.replacingOccurrences(of: "0.14.0", with: Crash.unreleasedVersion),
            at: looked.addingTimeInterval(3600))

        let crashes = Crash.reported(in: folder, since: looked, sharing: true, bundleID: bundleID)
        #expect(crashes.map(\.type) == ["EXC_BREAKPOINT", "NSInvalidArgumentException"])
        #expect(Crash.reported(in: folder, since: nil, sharing: true, bundleID: bundleID).isEmpty)
        #expect(Crash.reported(in: folder, since: looked, sharing: false, bundleID: bundleID).isEmpty)
        #expect(
            Crash.reported(in: folder.appending(path: "missing"), since: looked, sharing: true, bundleID: bundleID)
                .isEmpty)
    }
}

private enum Fixture {
    static let trap = #"""
        {"app_name":"Fragments","timestamp":"2026-12-20 10:15:31.00 -0800","app_version":"0.14.0","slice_uuid":"8e1c9a40-2f3b-3c55-9d0e-6a7b8c9d0e1f","build_version":"1","platform":1,"bundleID":"tech.meehan.fragments","share_with_app_devs":0,"is_first_party":0,"bug_type":"309","os_version":"macOS 15.2 (24C101)","roots_installed":0,"name":"Fragments","incident_id":"3B0F2C8E-1D4A-4E6B-9C2D-7A8B9C0D1E2F"}
        {
          "uptime" : 86000,
          "procRole" : "Background",
          "version" : 2,
          "userID" : 501,
          "deployVersion" : 210,
          "modelCode" : "Mac14,2",
          "coalitionID" : 1423,
          "osVersion" : {
            "train" : "macOS 15.2",
            "build" : "24C101",
            "releaseType" : "User"
          },
          "captureTime" : "2026-12-20 10:15:30.8473 -0800",
          "codeSigningMonitor" : 1,
          "incident" : "3B0F2C8E-1D4A-4E6B-9C2D-7A8B9C0D1E2F",
          "pid" : 4321,
          "translated" : false,
          "cpuType" : "ARM-64",
          "roots_installed" : 0,
          "bug_type" : "309",
          "procLaunch" : "2026-12-20 09:13:50.1100 -0800",
          "procStartAbsTime" : 2056339127745,
          "procExitAbsTime" : 2145263390661,
          "procName" : "Fragments",
          "procPath" : "\/Users\/USER\/Applications\/Fragments.app\/Contents\/MacOS\/Fragments",
          "bundleInfo" : {"CFBundleShortVersionString":"0.14.0","CFBundleVersion":"1","CFBundleIdentifier":"tech.meehan.fragments"},
          "storeInfo" : {"deviceIdentifierForVendor":"A1B2C3D4-0000-1111-2222-333344445555","thirdParty":true},
          "parentProc" : "launchd",
          "parentPid" : 1,
          "coalitionName" : "tech.meehan.fragments",
          "crashReporterKey" : "9F8E7D6C-5B4A-3928-1706-F5E4D3C2B1A0",
          "codeSigningID" : "tech.meehan.fragments",
          "codeSigningTeamID" : "",
          "codeSigningFlags" : 570425857,
          "codeSigningValidationCategory" : 10,
          "codeSigningTrustLevel" : 4294967295,
          "wakeTime" : 4212,
          "sleepWakeUUID" : "0D1E2F3A-4B5C-6D7E-8F90-A1B2C3D4E5F6",
          "sip" : "enabled",
          "exception" : {"codes":"0x0000000000000001, 0x0000000100a243d4","rawCodes":[1,4305601492],"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},
          "termination" : {"flags":0,"code":5,"namespace":"SIGNAL","indicator":"Trace\/BPT trap: 5","byProc":"exc handler","byPid":4321},
          "os_fault" : {"process":"Fragments"},
          "asi" : {"libswiftCore.dylib":["Fragments\/FragmentStore.swift:88: Fatal error: couldn't read \/Users\/nick\/.fragments\/20261220-101500.md"]},
          "faultingThread" : 0,
          "threads" : [{"triggered":true,"id":918273,"threadState":{"x":[{"value":0}],"pc":{"value":4305601492},"flavor":"ARM_THREAD_STATE64"},"queue":"com.apple.main-thread","frames":[{"imageOffset":181204,"symbol":"FragmentStore.load(_:)","symbolLocation":312,"imageIndex":0},{"imageOffset":179340,"symbol":"AppModel.handle(_:)","symbolLocation":96,"imageIndex":0},{"imageOffset":245616,"symbol":"-[NSApplication sendEvent:]","symbolLocation":1052,"imageIndex":1},{"imageOffset":5304,"symbol":"main","symbolLocation":40,"imageIndex":0},{"imageOffset":27544,"symbol":"start","symbolLocation":2840,"imageIndex":2}]},{"id":918290,"frames":[{"imageOffset":8920,"symbol":"start_wqthread","symbolLocation":8,"imageIndex":3}]}],
          "usedImages" : [
          {
            "source" : "P",
            "arch" : "arm64",
            "base" : 4305420288,
            "CFBundleShortVersionString" : "0.14.0",
            "CFBundleIdentifier" : "tech.meehan.fragments",
            "size" : 622592,
            "uuid" : "8e1c9a40-2f3b-3c55-9d0e-6a7b8c9d0e1f",
            "path" : "\/Users\/USER\/Applications\/Fragments.app\/Contents\/MacOS\/Fragments",
            "name" : "Fragments",
            "CFBundleVersion" : "1"
          },
          {
            "source" : "P",
            "arch" : "arm64e",
            "base" : 6574587904,
            "CFBundleShortVersionString" : "6.9",
            "CFBundleIdentifier" : "com.apple.AppKit",
            "size" : 21106688,
            "uuid" : "1a2b3c4d-5e6f-3a7b-8c9d-0e1f2a3b4c5d",
            "path" : "\/System\/Library\/Frameworks\/AppKit.framework\/Versions\/C\/AppKit",
            "name" : "AppKit",
            "CFBundleVersion" : "2575.30.101"
          },
          {
            "source" : "P",
            "arch" : "arm64e",
            "base" : 6537822208,
            "size" : 534608,
            "uuid" : "2b3c4d5e-6f70-3b8c-9d0e-1f2a3b4c5d6e",
            "path" : "\/usr\/lib\/dyld",
            "name" : "dyld"
          },
          {
            "source" : "P",
            "arch" : "arm64e",
            "base" : 6540226560,
            "size" : 53248,
            "uuid" : "3c4d5e6f-7081-3c9d-0e1f-2a3b4c5d6e7f",
            "path" : "\/usr\/lib\/system\/libsystem_pthread.dylib",
            "name" : "libsystem_pthread.dylib"
          },
          {
            "size" : 0,
            "source" : "A",
            "base" : 0,
            "uuid" : "00000000-0000-0000-0000-000000000000"
          }
        ],
          "sharedCache" : {"base":6536888320,"size":4865851392,"uuid":"4d5e6f70-8192-3d0e-1f2a-3b4c5d6e7f80"},
          "vmSummary" : "ReadOnly portion of Libraries: Total=1.5G resident=0K(0%) swapped_out_or_unallocated=1.5G(100%)",
          "legacyInfo" : {"threadTriggered":{"queue":"com.apple.main-thread"}},
          "logWritingSignature" : "5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f7081",
          "trialInfo" : {"rollouts":[],"experiments":[]}
        }
        """#

    static let exception = #"""
        {"app_name":"Fragments","timestamp":"2026-12-21 08:02:11.00 -0800","app_version":"0.14.0","slice_uuid":"8e1c9a40-2f3b-3c55-9d0e-6a7b8c9d0e1f","build_version":"1","platform":1,"bundleID":"tech.meehan.fragments","share_with_app_devs":0,"is_first_party":0,"bug_type":"309","os_version":"macOS 15.2 (24C101)","roots_installed":0,"name":"Fragments","incident_id":"3B0F2C8E-0000-4E6B-9C2D-7A8B9C0D1E2F"}
        {
          "modelCode" : "Mac14,2",
          "osVersion" : {"train":"macOS 15.2","build":"24C101","releaseType":"User"},
          "captureTime" : "2026-12-21 08:02:10.5120 -0800",
          "pid" : 4321,
          "procName" : "Fragments",
          "procPath" : "\/Users\/USER\/Applications\/Fragments.app\/Contents\/MacOS\/Fragments",
          "bundleInfo" : {"CFBundleShortVersionString":"0.14.0","CFBundleVersion":"1","CFBundleIdentifier":"tech.meehan.fragments"},
          "crashReporterKey" : "9F8E7D6C-5B4A-3928-1706-F5E4D3C2B1A0",
          "exception" : {"codes":"0x0000000000000000, 0x0000000000000000","rawCodes":[0,0],"type":"EXC_CRASH","signal":"SIGABRT"},
          "asi" : {"CoreFoundation":["*** Terminating app due to uncaught exception 'NSInvalidArgumentException', reason: '-[NSNull length]: unrecognized selector sent to instance 0x1f0b2c3d8'"],"libsystem_c.dylib":["abort() called"]},
          "lastExceptionBacktrace" : [{"imageOffset":1059904,"symbol":"__exceptionPreprocess","symbolLocation":176,"imageIndex":1},{"imageOffset":102308,"symbol":"objc_exception_throw","symbolLocation":60,"imageIndex":2},{"imageOffset":211020,"symbol":"PanelController.handle(_:)","symbolLocation":200,"imageIndex":0}],
          "faultingThread" : 0,
          "threads" : [{"triggered":true,"id":918273,"queue":"com.apple.main-thread","frames":[{"imageOffset":36104,"symbol":"__pthread_kill","symbolLocation":8,"imageIndex":3},{"imageOffset":1059904,"symbol":"__exceptionPreprocess","symbolLocation":176,"imageIndex":1}]}],
          "usedImages" : [
          {"source":"P","arch":"arm64","base":4305420288,"CFBundleIdentifier":"tech.meehan.fragments","size":622592,"uuid":"8e1c9a40-2f3b-3c55-9d0e-6a7b8c9d0e1f","path":"\/Users\/USER\/Applications\/Fragments.app\/Contents\/MacOS\/Fragments","name":"Fragments"},
          {"source":"P","arch":"arm64e","base":6538334208,"CFBundleIdentifier":"com.apple.CoreFoundation","size":5009408,"uuid":"5e6f7081-92a3-3b4c-5d6e-7f8091a2b3c4","path":"\/System\/Library\/Frameworks\/CoreFoundation.framework\/Versions\/A\/CoreFoundation","name":"CoreFoundation"},
          {"source":"P","arch":"arm64e","base":6533398528,"size":286720,"uuid":"6f708192-a3b4-3c5d-6e7f-8091a2b3c4d5","path":"\/usr\/lib\/libobjc.A.dylib","name":"libobjc.A.dylib"},
          {"source":"P","arch":"arm64e","base":6536380416,"size":241664,"uuid":"708192a3-b4c5-3d6e-7f80-91a2b3c4d5e6","path":"\/usr\/lib\/system\/libsystem_kernel.dylib","name":"libsystem_kernel.dylib"}
        ]
        }
        """#
}
