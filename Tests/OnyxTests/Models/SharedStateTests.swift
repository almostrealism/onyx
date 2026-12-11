import XCTest
@testable import OnyxCore
@testable import OnyxLib

/// The merge that decides whether a sync keeps or loses a note.
///
/// Every case here is a way someone's writing disappears, so they are
/// written as "what must survive" rather than "what the function returns".
/// The distinction that carries all the weight: a note missing from one
/// side is a DELETION only when we have a shadow proving that side once had
/// it. Without one it's simply news, and news never deletes.
final class SharedStateNoteMergeTests: XCTestCase {

    private func note(_ text: String, age: TimeInterval = 0) -> SessionNote {
        SessionNote(sessionID: "k", text: text, updated: Date().addingTimeInterval(-age))
    }

    private func merge(base: [String: SessionNote]?,
                       local: [String: SessionNote],
                       remote: [String: SessionNote]) -> [String: SessionNote] {
        SharedStateMerge.mergeNotes(base: base, local: local, remote: remote)
    }

    // MARK: - No shadow (first sync, or the user moved home host)

    func testWithoutAShadowBothSidesSurvive() {
        let merged = merge(base: nil,
                           local: ["a": note("mine")],
                           remote: ["b": note("theirs")])
        XCTAssertEqual(merged["a"]?.text, "mine")
        XCTAssertEqual(merged["b"]?.text, "theirs")
    }

    /// Adopting a host must never delete. The local copy not having a note
    /// the host has is not evidence of anything.
    func testWithoutAShadowNothingIsEverDeleted() {
        let merged = merge(base: nil, local: [:], remote: ["a": note("theirs")])
        XCTAssertEqual(merged["a"]?.text, "theirs")
        let other = merge(base: nil, local: ["a": note("mine")], remote: [:])
        XCTAssertEqual(other["a"]?.text, "mine")
    }

    func testWithoutAShadowTheNewerEditWins() {
        let merged = merge(base: nil,
                           local: ["a": note("older", age: 600)],
                           remote: ["a": note("newer", age: 10)])
        XCTAssertEqual(merged["a"]?.text, "newer")
    }

    // MARK: - Three-way

    func testADeletionOnTheOtherMachineIsHonored() {
        let shared = note("both had this")
        let merged = merge(base: ["a": shared], local: ["a": shared], remote: [:])
        XCTAssertNil(merged["a"], "local never touched it, so the remote's deletion stands")
    }

    func testADeletionHereIsHonored() {
        let shared = note("both had this")
        let merged = merge(base: ["a": shared], local: [:], remote: ["a": shared])
        XCTAssertNil(merged["a"])
    }

    func testAnEditHereBeatsUnchangedThere() {
        let old = note("old", age: 900)
        let merged = merge(base: ["a": old], local: ["a": note("edited")], remote: ["a": old])
        XCTAssertEqual(merged["a"]?.text, "edited")
    }

    func testTwoConcurrentEditsResolveToTheNewer() {
        let old = note("old", age: 9_000)
        let merged = merge(base: ["a": old],
                           local: ["a": note("mine", age: 600)],
                           remote: ["a": note("theirs", age: 10)])
        XCTAssertEqual(merged["a"]?.text, "theirs")
    }

    /// The asymmetry is deliberate: text someone wrote can't be recovered
    /// after a sync eats it, while deleting again is one keystroke.
    func testAnEditBeatsAConcurrentDeletion() {
        let old = note("old", age: 9_000)
        let kept = merge(base: ["a": old], local: ["a": note("still wanted")], remote: [:])
        XCTAssertEqual(kept["a"]?.text, "still wanted")
        let keptOther = merge(base: ["a": old], local: [:], remote: ["a": note("still wanted")])
        XCTAssertEqual(keptOther["a"]?.text, "still wanted")
    }

    func testANoteOnlyOneSideEverHadIsKept() {
        let merged = merge(base: [:], local: ["a": note("new here")], remote: [:])
        XCTAssertEqual(merged["a"]?.text, "new here")
    }

    func testAgreementNeedsNoRule() {
        let same = note("identical")
        let merged = merge(base: nil, local: ["a": same], remote: ["a": same])
        XCTAssertEqual(merged, ["a": same])
    }
}

/// Favorites merge by MEMBERSHIP. Which window shows a favorite is a
/// fact about one desk, not about the work.
final class SharedStateFavoriteMergeTests: XCTestCase {

    private func merge(base: [FavoriteEntry]?,
                       local: [FavoriteEntry],
                       remote: [FavoriteEntry]) -> [FavoriteEntry] {
        SharedStateMerge.mergeFavorites(base: base, local: local, remote: remote)
    }

    private func fav(_ id: String, windows: Set<Int> = [0]) -> FavoriteEntry {
        FavoriteEntry(sessionID: id, windows: windows)
    }

    func testRemoteAdditionsAreAppendedAfterLocalOrder() {
        let merged = merge(base: [], local: [fav("a"), fav("b")], remote: [fav("c")])
        XCTAssertEqual(merged.map(\.sessionID), ["a", "b", "c"])
    }

    func testLocalOrderIsPreserved() {
        let merged = merge(base: nil,
                           local: [fav("b"), fav("a")],
                           remote: [fav("a"), fav("b")])
        XCTAssertEqual(merged.map(\.sessionID), ["b", "a"],
                       "the user arranged the local order; the other machine's is not better")
    }

    func testWindowPlacementStaysLocal() {
        let merged = merge(base: nil,
                           local: [fav("a", windows: [2])],
                           remote: [fav("a", windows: [0, 1])])
        XCTAssertEqual(merged.first?.windows, [2])
    }

    func testUnfavoritingElsewhereIsHonoredWithAShadow() {
        let merged = merge(base: [fav("a"), fav("b")],
                           local: [fav("a"), fav("b")],
                           remote: [fav("a")])
        XCTAssertEqual(merged.map(\.sessionID), ["a"])
    }

    func testWithoutAShadowNothingIsUnfavorited() {
        let merged = merge(base: nil, local: [fav("a"), fav("b")], remote: [fav("a")])
        XCTAssertEqual(merged.map(\.sessionID), ["a", "b"])
    }

    func testAdditionsWinOverStaleAbsence() {
        // "c" is new locally and absent remotely; the shadow proves the
        // remote never had it, so it isn't a removal.
        let merged = merge(base: [fav("a")], local: [fav("a"), fav("c")], remote: [fav("a")])
        XCTAssertEqual(merged.map(\.sessionID), ["a", "c"])
    }
}

/// The bits around the merge: what counts as a change worth pushing, and
/// what the settings panel says.
final class SharedStateSyncTests: XCTestCase {

    func testAPushIsSkippedWhenOnlyTheTimestampDiffers() {
        let notes = ["a": SessionNote(sessionID: "a", text: "x")]
        let one = SharedState(notes: notes, favorites: [], updated: Date(), writtenBy: "laptop")
        let two = SharedState(notes: notes, favorites: [],
                              updated: Date().addingTimeInterval(-500), writtenBy: "studio")
        XCTAssertTrue(one.sameContent(as: two),
                      "otherwise two Macs on a timer rewrite the file at each other forever")
    }

    func testContentDifferencesAreSeen() {
        let one = SharedState(notes: ["a": SessionNote(sessionID: "a", text: "x")])
        let two = SharedState(notes: ["a": SessionNote(sessionID: "a", text: "y")])
        XCTAssertFalse(one.sameContent(as: two))
    }

    func testMergeStampsTheResultAsOurs() {
        let merged = SharedStateMerge.merge(
            base: nil,
            local: SharedState(writtenBy: "laptop"),
            remote: SharedState(writtenBy: "studio"))
        XCTAssertEqual(merged.writtenBy, "laptop",
                       "we are about to write the file, so we sign it")
    }

    // MARK: - Status text

    func testEveryStatusSaysWhatHappensToTheLocalCopy() {
        let waiting = SharedStateSync.statusLine(.waitingForHost, hostLabel: "studio",
                                                 lastWrittenBy: nil)
        XCTAssertTrue(waiting.contains("studio"))
        XCTAssertTrue(waiting.lowercased().contains("this mac"),
                      "an unreachable host must not read as data loss")

        let failed = SharedStateSync.statusLine(.failed("permission denied"),
                                                hostLabel: "studio", lastWrittenBy: nil)
        XCTAssertTrue(failed.contains("permission denied"), "say the host's own words")
        XCTAssertTrue(failed.lowercased().contains("unaffected"))
    }

    func testASyncedLineNamesTheOtherMachineWhenItWroteLast() {
        let line = SharedStateSync.statusLine(.synced(Date()), hostLabel: "studio",
                                              lastWrittenBy: "laptop")
        XCTAssertTrue(line.contains("laptop"))
    }

    /// Our own name adds nothing — of course this Mac wrote it.
    func testASyncedLineOmitsOurOwnName() {
        let line = SharedStateSync.statusLine(.synced(Date()), hostLabel: "studio",
                                              lastWrittenBy: SharedStateSync.thisMachine)
        XCTAssertFalse(line.contains(SharedStateSync.thisMachine))
    }

    func testLocalOnlyIsNotPhrasedAsAProblem() {
        let line = SharedStateSync.statusLine(.localOnly, hostLabel: nil, lastWrittenBy: nil)
        XCTAssertFalse(line.lowercased().contains("not synced"))
        XCTAssertTrue(line.lowercased().contains("this mac"))
    }

    func testAgoReadsLikeAPerson() {
        let now = Date()
        XCTAssertEqual(SharedStateSync.ago(now, now: now), "just now")
        XCTAssertEqual(SharedStateSync.ago(now.addingTimeInterval(-300), now: now), "5 min ago")
        XCTAssertEqual(SharedStateSync.ago(now.addingTimeInterval(-7200), now: now), "2h ago")
        XCTAssertEqual(SharedStateSync.ago(now.addingTimeInterval(-86400 * 3), now: now), "3d ago")
    }

    // MARK: - Reading scp's complaints

    /// Hosts print login banners on stderr. Reporting the first line means
    /// reporting the banner, which explains nothing.
    func testTheFailureLineIsTheOneThatNamesTheFailure() {
        let stderr = """
        ==========================================
        Welcome to studio. All access is logged.
        ==========================================
        scp: /home/me/.onyx/shared-state.json: Permission denied
        """
        XCTAssertEqual(SharedStateSync.shortError(stderr),
                       "scp: /home/me/.onyx/shared-state.json: Permission denied")
    }

    func testNoStderrMeansNothingToReport() {
        XCTAssertNil(SharedStateSync.shortError("   \n  "))
    }

    func testAnUnrecognizedComplaintIsStillShown() {
        XCTAssertEqual(SharedStateSync.shortError("something odd happened"),
                       "something odd happened")
    }
}

/// How quickly one Mac sees the other's change.
///
/// The budget is end-to-end and stated as a promise to the user: a note
/// written (or cleared) on one machine should be on the other inside about
/// a minute. That is the write-side debounce plus the read-side poll, so
/// both halves are asserted here — changing either one silently changes
/// what the feature is.
final class SharedStateCadenceTests: XCTestCase {

    /// The number that matters. 4s debounce + 60s poll ≈ 64s worst case,
    /// ~34s average.
    func testTheEndToEndBudgetIsAboutAMinute() {
        let worstCase = SharedStateSync.Cadence.active + 4
        XCTAssertLessThanOrEqual(worstCase, 70,
                                 "a change should reach the other machine inside about a minute")
    }

    func testAnIdleMacBacksOff() {
        XCTAssertGreaterThan(SharedStateSync.Cadence.idle,
                             SharedStateSync.Cadence.active,
                             "a screen nobody is looking at doesn't need minute-by-minute polling")
    }

    func testAFirstTickAlwaysRuns() {
        XCTAssertTrue(SharedStateSync.Cadence.shouldRun(now: Date(), lastAttempt: nil,
                                                        isActive: false))
    }

    func testAnActiveMacPollsAtTheActiveInterval() {
        let now = Date()
        let justBefore = now.addingTimeInterval(-(SharedStateSync.Cadence.active - 1))
        XCTAssertFalse(SharedStateSync.Cadence.shouldRun(now: now, lastAttempt: justBefore,
                                                         isActive: true))
        let due = now.addingTimeInterval(-SharedStateSync.Cadence.active)
        XCTAssertTrue(SharedStateSync.Cadence.shouldRun(now: now, lastAttempt: due,
                                                        isActive: true))
    }

    /// The same elapsed time is due when you're looking and not when
    /// you aren't — that IS the back-off.
    func testAnIdleMacSkipsTicksThatAnActiveOneWouldTake() {
        let now = Date()
        let aMinuteAgo = now.addingTimeInterval(-SharedStateSync.Cadence.active)
        XCTAssertTrue(SharedStateSync.Cadence.shouldRun(now: now, lastAttempt: aMinuteAgo,
                                                        isActive: true))
        XCTAssertFalse(SharedStateSync.Cadence.shouldRun(now: now, lastAttempt: aMinuteAgo,
                                                         isActive: false))
    }

    func testAnIdleMacStillPollsEventually() {
        let now = Date()
        let longAgo = now.addingTimeInterval(-SharedStateSync.Cadence.idle)
        XCTAssertTrue(SharedStateSync.Cadence.shouldRun(now: now, lastAttempt: longAgo,
                                                        isActive: false))
    }

    /// Activation syncs immediately — walking back to a Mac is exactly when
    /// you expect to see what the other one did — but ⌘-tabbing repeatedly
    /// must not turn into a poll loop.
    func testTheActivationThrottleIsShortButNotZero() {
        XCTAssertGreaterThan(SharedStateSync.Cadence.activationThrottle, 0)
        XCTAssertLessThan(SharedStateSync.Cadence.activationThrottle,
                          SharedStateSync.Cadence.active,
                          "activation must beat the regular tick or it adds nothing")
    }
}

/// Tracked pipelines travel with notes and favorites.
///
/// Matched on the PARSED id, not the URL text. The same pipeline has
/// several spellings — a trailing slash, http vs https, a pasted trailing
/// newline — and two machines that added it by different routes must end
/// up with ONE entry, since duplicates produce colliding ids downstream.
///
/// Note what is deliberately NOT collapsed: a workflow page and a run page
/// on the same repo are different targets (track-over-time vs one frozen
/// run) and keep separate ids, so both survive.
final class SharedStatePipelineMergeTests: XCTestCase {

    private func merge(base: [String]?, local: [String], remote: [String]) -> [String] {
        SharedStateMerge.mergePipelines(base: base, local: local, remote: remote)
    }

    private let workflowPage =
        "https://github.com/acme/api/actions/workflows/ci.yml"
    private let runPage =
        "https://github.com/acme/api/actions/runs/123456"

    func testAPipelineAddedElsewhereArrives() {
        let merged = merge(base: [], local: [], remote: [workflowPage])
        XCTAssertEqual(merged, [workflowPage])
    }

    func testRemovingOneElsewhereRemovesItHere() {
        let merged = merge(base: [workflowPage], local: [workflowPage], remote: [])
        XCTAssertTrue(merged.isEmpty)
    }

    func testWithoutAShadowNothingIsRemoved() {
        let merged = merge(base: nil, local: [workflowPage], remote: [])
        XCTAssertEqual(merged, [workflowPage], "adopting a host must not untrack anything")
    }

    /// The same pipeline reached by two routes is one pipeline.
    func testTwoSpellingsOfOnePipelineCollapse() throws {
        let withSlash = workflowPage + "/"
        XCTAssertEqual(PipelineSpec.parse(workflowPage)?.id,
                       PipelineSpec.parse(withSlash)?.id,
                       "premise: these are the same pipeline to the parser")

        let merged = merge(base: [], local: [workflowPage], remote: [withSlash])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first, workflowPage, "the local spelling is the one typed here")
    }

    /// …but two genuinely different targets on the same repo both stay.
    func testAWorkflowAndAFrozenRunAreNotTheSamePipeline() {
        XCTAssertNotEqual(PipelineSpec.parse(workflowPage)?.id,
                          PipelineSpec.parse(runPage)?.id)
        let merged = merge(base: [], local: [workflowPage], remote: [runPage])
        XCTAssertEqual(merged.count, 2)
    }

    func testLocalOrderIsKeptAndRemoteAdditionsAppended() {
        let a = "https://github.com/acme/a/actions/workflows/ci.yml"
        let b = "https://github.com/acme/b/actions/workflows/ci.yml"
        let c = "https://github.com/acme/c/actions/workflows/ci.yml"
        XCTAssertEqual(merge(base: [], local: [b, a], remote: [c]), [b, a, c])
    }

    func testDuplicatesAlreadyInTheListAreCollapsed() {
        let merged = merge(base: nil, local: [workflowPage, workflowPage], remote: [])
        XCTAssertEqual(merged.count, 1)
    }

    // MARK: - The bundle

    /// A token is a credential for one person on one machine. Putting one
    /// in a file on a shared host to save typing it twice is not a trade
    /// this feature gets to make for the user.
    func testTokensAreNotInTheSharedBundle() throws {
        var state = SharedState()
        state.githubPipelines = ["https://github.com/acme/api/actions/workflows/ci.yml"]
        let json = try XCTUnwrap(String(data: try JSONEncoder().encode(state), encoding: .utf8))
        XCTAssertFalse(json.lowercased().contains("token"))
        XCTAssertTrue(json.contains("githubPipelines"))
    }

    /// Adding a field must never stop two machines syncing. The
    /// synthesized decoder requires every key — so this type decodes field
    /// by field, and a file written before pipelines existed still reads.
    func testAFileFromAnOlderVersionStillDecodes() throws {
        let old = """
        {"notes":{},"favorites":[],"updated":"2026-01-01T00:00:00Z","writtenBy":"laptop"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(SharedState.self, from: Data(old.utf8))
        XCTAssertEqual(state.writtenBy, "laptop")
        XCTAssertTrue(state.githubPipelines.isEmpty)
        XCTAssertTrue(state.gitlabPipelines.isEmpty)
    }

    /// …and one from a FUTURE version, with fields we don't know, must not
    /// throw either — the sync refuses to overwrite what it can't read.
    func testAFileFromANewerVersionStillDecodes() throws {
        let future = """
        {"notes":{},"favorites":[],"somethingNew":{"a":1},"writtenBy":"studio"}
        """
        let state = try JSONDecoder().decode(SharedState.self, from: Data(future.utf8))
        XCTAssertEqual(state.writtenBy, "studio")
    }

    func testPipelineChangesCountAsAContentChangeWorthPushing() {
        var a = SharedState()
        var b = SharedState()
        b.githubPipelines = ["https://github.com/acme/api/actions/workflows/ci.yml"]
        XCTAssertFalse(a.sameContent(as: b))
        a.githubPipelines = b.githubPipelines
        XCTAssertTrue(a.sameContent(as: b))
    }
}

/// The wipe.
///
/// From a real event log, one machine, no other Onyx connected:
///
///   2:24  shared state: no copy at mac-studio:.onyx/shared-state.json yet
///   2:29  mac-studio: no marker over a plain pipe — retrying with a terminal
///   3:03  mac-studio: failed over to standby connection
///   3:12  shared state synced with mac-studio: 0 notes, 0 favorites, 0 pipelines
///
/// A fetch came back empty-handed while the connection was flapping. The
/// sync merged against `.empty`, and with a shadow in hand the three-way
/// merge reads "in the shadow, absent from the remote" as a DELETION — so
/// it deleted everything, then pushed the emptiness to the host, where the
/// next machine would have picked it up as the truth.
///
/// A missing file is not a deletion. It is the absence of evidence, and
/// the transfer that reports it is the same transfer that fails when the
/// network is unhappy.
final class SharedStateWipeTests: XCTestCase {

    private func populated() -> SharedState {
        SharedState(notes: ["a": SessionNote(sessionID: "a", text: "keep me")],
                    favorites: [FavoriteEntry(sessionID: "a", windows: [0])],
                    githubPipelines: ["https://github.com/acme/api/actions/workflows/ci.yml"])
    }

    /// The merge itself, at the moment it went wrong: shadow present,
    /// local intact, remote reporting nothing.
    func testMergingAgainstAnEmptyRemoteWouldHaveDeletedEverything() {
        let state = populated()
        let merged = SharedStateMerge.merge(base: state, local: state, remote: .empty)
        XCTAssertTrue(merged.isEmpty,
                      """
                      This is the BUG, asserted so the reasoning stays visible: a \
                      three-way merge against an empty remote is a total deletion. \
                      The fix is never to call it with one — see the refusal below \
                      and SharedStateSync's handling of a missing copy.
                      """)
    }

    // MARK: - The backstop

    func testEmptyingEverythingInOneStepIsRefused() {
        let refusal = SharedStateSync.refusal(previous: populated(), next: .empty)
        XCTAssertNotNil(refusal)
        XCTAssertTrue(refusal?.contains("1 notes") == true, "say what was at stake")
        XCTAssertTrue(refusal?.contains("nothing was changed") == true)
    }

    /// A fresh machine with nothing on it must still be able to sync.
    func testAnEmptyStateIsFineWhenThereWasNothingToLose() {
        XCTAssertNil(SharedStateSync.refusal(previous: .empty, next: .empty))
    }

    /// Ordinary deletions are still allowed — the guard is about losing
    /// EVERYTHING at once, not about losing anything.
    func testClearingTheLastNoteIsAllowedWhileOtherThingsRemain() {
        let before = populated()
        var after = before
        after.notes = [:]
        XCTAssertNil(SharedStateSync.refusal(previous: before, next: after))
    }

    func testRemovingMostThingsIsAllowed() {
        var after = SharedState()
        after.notes = ["a": SessionNote(sessionID: "a", text: "the only survivor")]
        XCTAssertNil(SharedStateSync.refusal(previous: populated(), next: after))
    }

    // MARK: - Backups

    /// The user's rule: a backup must never be replaced by a copy with
    /// nothing in it, because that is exactly when it is needed. Otherwise
    /// the data is lost twice — once in the file, once in the backup on
    /// the next tick.
    func testTheRemoteBackupIsTakenWhenWritingRealContent() {
        let script = SharedStateSync.moveIntoPlaceScript(backingUp: true)
        XCTAssertTrue(script.contains("cp "), script)
        XCTAssertTrue(script.contains(SharedStateSync.backupFilename))
        XCTAssertTrue(script.contains("mv "), "and the move still happens")
    }

    func testTheRemoteBackupIsNotTouchedWhenWritingNothing() {
        let script = SharedStateSync.moveIntoPlaceScript(backingUp: false)
        XCTAssertFalse(script.contains("cp "),
                       "an empty write must leave the last good backup alone")
        XCTAssertFalse(script.contains(SharedStateSync.backupFilename))
        XCTAssertTrue(script.contains("mv "))
    }

    /// Both remote paths are scp paths: no shell expansion (see the SFTP
    /// lesson), and the backup sits beside the file it backs up.
    func testTheBackupPathIsFetchableByScp() {
        XCTAssertFalse(SharedStateSync.remoteBackupPath.contains("$"))
        XCTAssertTrue(SharedStateSync.remoteBackupPath.hasPrefix(".onyx/"))
        XCTAssertTrue(SharedStateSync.moveIntoPlaceScript(backingUp: true)
            .contains(SharedStateSync.backupFilename))
    }

    func testIsEmptyMeansAllOfIt() {
        XCTAssertTrue(SharedState.empty.isEmpty)
        XCTAssertFalse(populated().isEmpty)
        var onlyPipelines = SharedState()
        onlyPipelines.gitlabPipelines = ["https://gitlab.com/a/b/-/pipelines/1"]
        XCTAssertFalse(onlyPipelines.isEmpty, "one entry anywhere is not empty")
    }
}

/// A note typed WHILE a sync is in flight must survive it.
///
/// The report: "I have to enter session notes a bunch of times before they
/// actually attach." The cause was a read-modify-write race. `run()` took a
/// snapshot of local state, then spent seconds fetching over ssh, then
/// merged using that stale snapshot and wrote the result back over the
/// store — erasing anything typed in between. Activation triggers a sync,
/// so the worst window is the few seconds after switching to Onyx, which
/// is exactly when someone sits down and writes a note.
///
/// These assert the MERGE ARITHMETIC of both orderings, since the fix is
/// which snapshot is fed in.
final class SharedStateConcurrentEditTests: XCTestCase {

    private let existing = SessionNote(sessionID: "a", text: "already here")
    private func justTyped() -> SessionNote {
        SessionNote(sessionID: "b", text: "typed while the sync was running")
    }

    /// What the old code did: merge with the snapshot from BEFORE the edit.
    /// Against an unchanged remote, the new note isn't in local, isn't in
    /// the shadow, and simply never appears — and the apply then writes
    /// that set over the store, deleting it.
    func testTheStaleSnapshotLosesTheNote() {
        let base: [String: SessionNote] = ["a": existing]
        let staleLocal = base                       // taken before typing
        let merged = SharedStateMerge.mergeNotes(base: base, local: staleLocal,
                                                 remote: base)
        XCTAssertNil(merged["b"],
                     "this is the bug, kept visible: the note is not in the result, "
                     + "so applying the result removes it from the store")
    }

    /// What it does now: the snapshot is taken at apply time, so the note
    /// is part of `local` and reads as an addition.
    func testTheFreshSnapshotKeepsIt() {
        let base: [String: SessionNote] = ["a": existing]
        var freshLocal = base
        freshLocal["b"] = justTyped()               // typed during the fetch
        let merged = SharedStateMerge.mergeNotes(base: base, local: freshLocal,
                                                 remote: base)
        XCTAssertEqual(merged["b"]?.text, "typed while the sync was running")
        XCTAssertNotNil(merged["a"], "and the note that was already there stays")
    }

    /// And it still survives when the other machine changed something else
    /// in the same window — the common case once two Macs are syncing.
    func testItSurvivesAlongsideARemoteChange() {
        let base: [String: SessionNote] = ["a": existing]
        var freshLocal = base
        freshLocal["b"] = justTyped()
        var remote = base
        remote["c"] = SessionNote(sessionID: "c", text: "from the other Mac")

        let merged = SharedStateMerge.mergeNotes(base: base, local: freshLocal, remote: remote)
        XCTAssertNotNil(merged["b"], "mine")
        XCTAssertNotNil(merged["c"], "theirs")
        XCTAssertNotNil(merged["a"], "and the one we both had")
    }

    /// An edit to an EXISTING note during the window is the same race with
    /// a different ending — the text would revert rather than vanish.
    func testAnEditDuringTheWindowIsNotReverted() {
        let base: [String: SessionNote] = ["a": existing]
        let edited = SessionNote(sessionID: "a", text: "changed my mind",
                                 updated: Date().addingTimeInterval(1))
        let merged = SharedStateMerge.mergeNotes(base: base, local: ["a": edited],
                                                 remote: base)
        XCTAssertEqual(merged["a"]?.text, "changed my mind")
    }
}

/// What a failed transfer means.
///
/// The distinction that lost a user's data: "the file isn't there" and "I
/// couldn't ask" look the same from outside, and treating the second as
/// the first let a flapping connection read as "the remote deleted
/// everything". Buried inside the I/O it was untestable, which is part of
/// why it was wrong.
final class SharedStateFetchVerdictTests: XCTestCase {

    private typealias Verdict = SharedStateSync.FetchVerdict

    /// 255 is ssh's own "I couldn't connect". Never a deletion.
    func testAConnectionFailureIsNotAMissingFile() {
        let verdict = SharedStateSync.classify(
            exit: 255, stderr: "ssh: connect to host build-01 port 22: Operation timed out")
        guard case .connectionFailure = verdict else {
            return XCTFail("expected a connection failure, got \(verdict)")
        }
    }

    /// The ordinary first sync against a host nobody has written to.
    func testAMissingFileIsReportedAsMissing() {
        let verdict = SharedStateSync.classify(
            exit: 1, stderr: "scp: .onyx/shared-state.json: No such file or directory")
        guard case .missing = verdict else {
            return XCTFail("expected missing, got \(verdict)")
        }
    }

    /// Reached the host, and it said no for a reason worth showing. This
    /// must NOT be read as "there is nothing there" — that is the shape of
    /// the wipe.
    func testARefusedTransferIsAFailureNotAnAbsence() {
        let verdict = SharedStateSync.classify(
            exit: 1, stderr: "scp: .onyx/shared-state.json: Permission denied")
        XCTAssertEqual(verdict, .transferFailure("scp: .onyx/shared-state.json: Permission denied"))
    }

    func testAQuietFailureWithNoMessageIsTreatedAsMissing() {
        guard case .missing(nil) = SharedStateSync.classify(exit: 1, stderr: "   ") else {
            return XCTFail("a silent exit 1 is the empty-host case")
        }
    }

    /// A login banner must not be mistaken for the reason.
    func testTheBannerIsNotTheVerdict() {
        let stderr = """
        ===========================================
        Authorized uses only. All activity monitored.
        ===========================================
        scp: .onyx/shared-state.json: No such file or directory
        """
        guard case .missing(let complaint) = SharedStateSync.classify(exit: 1, stderr: stderr) else {
            return XCTFail("expected missing")
        }
        XCTAssertTrue(complaint?.contains("No such file") == true, complaint ?? "nil")
    }

    /// A disk-full or quota error is a failure; silently treating it as an
    /// empty host would push our copy over whatever is there.
    func testAnUnrecognizedErrorIsAFailure() {
        guard case .transferFailure = SharedStateSync.classify(
            exit: 1, stderr: "scp: write failed: Disc quota exceeded") else {
            return XCTFail("an unknown error must not read as an absence")
        }
    }
}

/// The PR-workflow choice travels with the rest: which workflows show
/// under open PRs is a decision about the work, and making it twice —
/// once per Mac — is the kind of thing that makes a user stop trusting
/// that the two machines are the same.
final class SharedStateWorkflowChoiceTests: XCTestCase {

    private func merge(base: [String]?, local: [String], remote: [String]) -> [String] {
        SharedStateMerge.mergeNames(base: base, local: local, remote: remote)
    }

    func testAFileFromBeforeTheFieldExistedStillDecodes() throws {
        let old = #"{"notes":{},"favorites":[],"githubPipelines":[],"writtenBy":"laptop"}"#
        let state = try JSONDecoder().decode(SharedState.self, from: Data(old.utf8))
        XCTAssertEqual(state.prWorkflows, [])
        XCTAssertEqual(state.writtenBy, "laptop")
    }

    func testTheChoiceRoundTrips() throws {
        var state = SharedState()
        state.prWorkflows = ["CI"]
        let data = try JSONEncoder().encode(state)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("prWorkflows"))
        XCTAssertEqual(try JSONDecoder().decode(SharedState.self, from: data).prWorkflows, ["CI"])
    }

    /// Order carries no meaning, so it must not make two equal choices
    /// look different — that would be a push a minute between two Macs.
    func testOrderDoesNotCountAsAChange() {
        let a = SharedState(prWorkflows: ["Lint", "CI"])
        let b = SharedState(prWorkflows: ["CI", "Lint"])
        XCTAssertTrue(a.sameContent(as: b))
        XCTAssertFalse(a.sameContent(as: SharedState(prWorkflows: ["CI"])))
    }

    /// A copy holding only a workflow choice is not "empty" — the wipe
    /// guard must not read it as an absence.
    func testAChoiceAloneIsContent() {
        XCTAssertFalse(SharedState(prWorkflows: ["CI"]).isEmpty)
        XCTAssertTrue(SharedState().isEmpty)
    }

    // MARK: - Merge

    func testWithNoShadowBothSidesChoicesAreKept() {
        XCTAssertEqual(merge(base: nil, local: ["CI"], remote: ["Lint"]), ["CI", "Lint"])
    }

    /// Switched off on one Mac → off everywhere, once a shadow says it
    /// was on before.
    func testSwitchingOffOnOneMacIsHonored() {
        XCTAssertEqual(merge(base: ["CI", "Lint"], local: ["CI"], remote: ["CI", "Lint"]), ["CI"])
        XCTAssertEqual(merge(base: ["CI", "Lint"], local: ["CI", "Lint"], remote: ["Lint"]), ["Lint"])
    }

    func testSwitchingOnOnOneMacIsHonored() {
        XCTAssertEqual(merge(base: ["CI"], local: ["CI"], remote: ["CI", "Lint"]), ["CI", "Lint"])
    }

    func testTheFullMergeCarriesTheChoice() {
        let local = SharedState(prWorkflows: ["CI"])
        let remote = SharedState(prWorkflows: ["Lint"])
        XCTAssertEqual(SharedStateMerge.merge(base: nil, local: local, remote: remote).prWorkflows,
                       ["CI", "Lint"])
    }

    // MARK: - PR labels, which travel the same way

    func testTheLabelChoiceRoundTripsAndOlderFilesDecode() throws {
        let old = #"{"notes":{},"prWorkflows":["CI"]}"#
        XCTAssertEqual(try JSONDecoder().decode(SharedState.self, from: Data(old.utf8)).prLabels, [])

        let state = SharedState(prLabels: ["needs-human", "agent: ready"])
        let back = try JSONDecoder().decode(SharedState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(back.prLabels, ["agent: ready", "needs-human"])
    }

    func testALabelChoiceIsContentAndAChange() {
        XCTAssertFalse(SharedState(prLabels: ["ready"]).isEmpty)
        XCTAssertFalse(SharedState(prLabels: ["ready"]).sameContent(as: SharedState()))
        XCTAssertTrue(SharedState(prLabels: ["a", "b"]).sameContent(as: SharedState(prLabels: ["b", "a"])))
    }

    func testTheFullMergeCarriesTheLabelChoice() {
        let merged = SharedStateMerge.merge(base: SharedState(prLabels: ["a", "b"]),
                                            local: SharedState(prLabels: ["a"]),
                                            remote: SharedState(prLabels: ["a", "b", "c"]))
        XCTAssertEqual(merged.prLabels, ["a", "c"], "b switched off here, c on there")
    }
}

/// What the shared state grew for the iPhone and iPad (docs/ios-plan.md):
/// hosts, settings, and the rule that nothing a newer Onyx wrote is lost.
final class SharedStateGrowthTests: XCTestCase {

    private func decode(_ json: String) throws -> SharedState {
        try JSONDecoder().decode(SharedState.self, from: Data(json.utf8))
    }

    func testAFileFromBeforeTheNewFieldsStillReads() throws {
        let old = try decode(#"{"notes":{},"favorites":[],"githubPipelines":["https://github.com/o/r/actions/workflows/ci.yml"]}"#)
        XCTAssertEqual(old.githubPipelines.count, 1)
        XCTAssertEqual(old.hosts, [])
        XCTAssertEqual(old.settings, [:])
    }

    /// A newer Onyx's fields survive an older one's read, merge and write.
    func testFieldsThisBuildDoesntKnowAreKept() throws {
        let remote = try decode(#"{"notes":{},"favorites":[],"futureThing":{"a":[1,true,"x"]},"settings":{"someNewSetting":42}}"#)
        XCTAssertEqual(remote.unknownFields["futureThing"], .object(["a": .array([.number(1), .bool(true), .string("x")])]))
        let local = SharedState(writtenBy: "me",
                                settings: SharedStateSync.localSettings(own: [:], known: remote.settings))
        let merged = SharedStateMerge.merge(base: remote, local: local, remote: remote)
        let written = try JSONEncoder().encode(merged)
        let back = try JSONDecoder().decode(SharedState.self, from: written)
        XCTAssertEqual(back.unknownFields["futureThing"], remote.unknownFields["futureThing"])
        XCTAssertEqual(back.settings["someNewSetting"], .number(42), "an unknown SETTING is kept too")
    }

    func testHostsAndSettingsDontCountAsContent() {
        let state = SharedState(hosts: [HostConfig(label: "h", ssh: SSHConfig(host: "h"))],
                                settings: ["use12HourClock": .bool(true)])
        XCTAssertTrue(state.isEmpty, "the wipe guard protects notes, favorites and pipelines")
        XCTAssertFalse(state.sameContent(as: SharedState()), "but a change to them is still pushed")
    }

    // MARK: - Settings

    func testANewDeviceAdoptsTheSettingsItFinds() {
        let mine = SharedState(settings: ["use12HourClock": .bool(false), "agendaPane": .string("reminders")])
        let theirs = SharedState(settings: ["use12HourClock": .bool(true), "agendaPane": .string("calendar")])
        let merged = SharedStateMerge.merge(base: nil, local: mine, remote: theirs)
        XCTAssertEqual(merged.settings, theirs.settings,
                       "a first sync has only defaults to offer; they must not reset everyone else")
    }

    /// A Mac that synced notes before settings existed has a shadow with
    /// no settings in it. That is "never synced these", not "had none".
    func testASettingNeverSyncedBeforeIsAdoptedToo() {
        let oldShadow = SharedState(notes: [:])
        let mine = SharedState(settings: ["githubRepos": .array([.string("mine")])])
        let theirs = SharedState(settings: ["githubRepos": .array([.string("theirs")])])
        XCTAssertEqual(SharedStateMerge.merge(base: oldShadow, local: mine, remote: theirs).settings, theirs.settings)
        let nobodyElse = SharedState()
        XCTAssertEqual(SharedStateMerge.merge(base: oldShadow, local: mine, remote: nobodyElse).settings, mine.settings,
                       "the first device to sync a setting publishes it")
    }

    func testAChangedSettingTravels() {
        let base = SharedState(settings: ["use12HourClock": .bool(false)])
        let mine = SharedState(settings: ["use12HourClock": .bool(true)])
        XCTAssertEqual(SharedStateMerge.merge(base: base, local: mine, remote: base).settings["use12HourClock"], .bool(true))
        XCTAssertEqual(SharedStateMerge.merge(base: base, local: base, remote: mine).settings["use12HourClock"], .bool(true))
    }

    func testBothChangedLocalWins() {
        let base = SharedState(settings: ["agendaPane": .string("reminders")])
        let mine = SharedState(settings: ["agendaPane": .string("calendar")])
        let theirs = SharedState(settings: ["agendaPane": .string("other")])
        XCTAssertEqual(SharedStateMerge.merge(base: base, local: mine, remote: theirs).settings["agendaPane"],
                       .string("calendar"))
    }

    // MARK: - Hosts

    private let a = HostConfig(id: UUID(), label: "a", ssh: SSHConfig(host: "a"))
    private let b = HostConfig(id: UUID(), label: "b", ssh: SSHConfig(host: "b"))
    private let c = HostConfig(id: UUID(), label: "c", ssh: SSHConfig(host: "c"))

    /// Each device owns its own hosts and leaves the others' alone.
    func testADeviceOnlyAnswersForItsOwnHosts() {
        // This Mac has a; another Mac published b. This Mac used to have c.
        let local = SharedStateSync.localHosts(own: [a], published: [a.id, c.id], known: [a, b, c])
        XCTAssertEqual(local.map(\.label), ["a", "b"], "b is someone else's; c was ours and is gone")
        let base = SharedState(hosts: [a, b, c])
        let merged = SharedStateMerge.merge(base: base, local: SharedState(hosts: local), remote: base)
        XCTAssertEqual(merged.hosts.map(\.label), ["a", "b"])
    }

    func testAnotherDevicesNewHostIsntDeletedByThisOne() {
        let base = SharedState(hosts: [a])
        let remote = SharedState(hosts: [a, b])   // the other Mac added b
        let local = SharedStateSync.localHosts(own: [a], published: [a.id], known: base.hosts)
        let merged = SharedStateMerge.merge(base: base, local: SharedState(hosts: local), remote: remote)
        XCTAssertEqual(Set(merged.hosts.map(\.label)), ["a", "b"])
    }

    func testAPhoneLeavesTheHostListAsItIs() {
        let remote = SharedState(hosts: [a, b])
        let local = SharedStateSync.localHosts(own: nil, published: [], known: remote.hosts)
        let merged = SharedStateMerge.merge(base: remote, local: SharedState(hosts: local), remote: remote)
        XCTAssertEqual(merged.hosts, remote.hosts)
    }
}

/// The settings that follow the user, named one by one: adding a setting
/// here changes what other devices do, so it should be a decision.
final class SharedSettingsTests: XCTestCase {

    func testTheSharedSettingsAreExactlyThese() {
        XCTAssertEqual(Set(SharedSetting.allCases.map(\.rawValue)), [
            "prDraftFilter", "prSortByLabels", "prLabelOrder", "remindersLists", "remindersDueSoonOnly",
            "agendaPane", "extraTimezones", "use12HourClock", "claudeHooksGatePermissions",
            "githubRepos", "githubUsername", "githubMineOnly",
            "gitlabProjects", "gitlabUsername", "gitlabMineOnly",
            "flowtreeURL", "flowtreeClientID", "timingProjects",
        ])
    }

    /// Where alerts go is per machine by rule (CLAUDE.md); so are the
    /// window's own settings.
    func testPerMachineSettingsStayLocal() {
        let names = Set(SharedSetting.allCases.map(\.rawValue))
        for local in ["externalDelivery", "windowOpacity", "lastSessionByWindow", "sshEngine",
                      "windowAccents", "simpleShowSidePanel", "showMenuBarItem",
                      // The overlay's chips and grouping are how THIS screen is
                      // arranged; the phone has neither.
                      "prGrouping", "prFilterLabels", "prFilterOrgs"] {
            XCTAssertFalse(names.contains(local), "\(local) belongs to one machine")
        }
    }

    func testEverySettingRoundTrips() {
        var config = AppearanceConfig()
        config.prDraftFilter = .hideDrafts
        config.prSortByLabels = true
        config.prLabelOrder = ["urgent", "ready"]
        config.remindersLists = ["Work", "Home"]
        config.remindersDueSoonOnly = true
        config.agendaPane = .calendar
        config.extraTimezones = ["Asia/Tokyo"]
        config.use12HourClock = true
        config.claudeHooksGatePermissions = true
        let snapshot = SharedSetting.snapshot(of: config).filter { SharedSetting(rawValue: $0.key)?.livesInAStore == false }
        XCTAssertEqual(snapshot.count, SharedSetting.allCases.filter { !$0.livesInAStore }.count)
        let applied = SharedSetting.applying(snapshot, to: AppearanceConfig())
        XCTAssertEqual(SharedSetting.snapshot(of: applied).filter { snapshot.keys.contains($0.key) }, snapshot)
    }

    func testAValueOfTheWrongShapeIsIgnored() {
        let applied = SharedSetting.applying(["use12HourClock": .string("yes please"),
                                              "notASetting": .bool(true)],
                                             to: AppearanceConfig())
        XCTAssertFalse(applied.use12HourClock)
    }
}

/// The routes an iPad reaches hosts by (`SharedState.routes`).
final class SharedStateRoutesTests: XCTestCase {

    private func host(_ id: UUID) -> HostConfig { HostConfig(id: id, label: "h", ssh: SSHConfig(host: "h")) }
    private func route(_ id: UUID, port: Int = 22) -> HomeHostPointer {
        HomeHostPointer(hostID: id, label: "h", address: "10.0.0.1", port: port, user: "me", hostKey: "k")
    }

    func testRoutesRoundTripAndOlderCopiesDecode() throws {
        let id = UUID()
        let state = SharedState(hosts: [host(id)], routes: [id.uuidString: route(id)])
        let back = try JSONDecoder().decode(SharedState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(back.routes, state.routes)
        let old = try JSONDecoder().decode(SharedState.self, from: Data(#"{"notes":{}}"#.utf8))
        XCTAssertEqual(old.routes, [:])
    }

    func testARouteGoesWhenItsHostDoes() {
        let kept = UUID(), gone = UUID()
        let base = SharedState(hosts: [host(kept), host(gone)],
                               routes: [kept.uuidString: route(kept), gone.uuidString: route(gone)])
        var local = base
        local.hosts = [host(kept)]
        let merged = SharedStateMerge.merge(base: base, local: local, remote: base)
        XCTAssertEqual(Array(merged.routes.keys), [kept.uuidString])
    }

    func testAReprovedRouteReplacesTheOldOne() {
        let id = UUID()
        let base = SharedState(hosts: [host(id)], routes: [id.uuidString: route(id)])
        var local = base
        local.routes = SharedStateSync.localRoutes(own: [route(id, port: 2222)], known: base.routes)
        let merged = SharedStateMerge.merge(base: base, local: local, remote: base)
        XCTAssertEqual(merged.routes[id.uuidString]?.port, 2222)
        XCTAssertFalse(merged.sameContent(as: base), "a changed route is a change worth pushing")
    }

    /// A device that proves none — the iPhone, the iPad — echoes what it
    /// knows, which the merge reads as no change.
    func testADeviceWithoutRoutesLeavesThemAlone() {
        let id = UUID()
        let known = [id.uuidString: route(id)]
        XCTAssertEqual(SharedStateSync.localRoutes(own: nil, known: known), known)
    }
}
