package com.ensignenterprises.runner.core.groups

import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.friends.LockingKey
import com.ensignenterprises.runner.core.friends.PhoneKeys
import com.ensignenterprises.runner.core.friends.SavedFile
import com.ensignenterprises.runner.core.friends.SentBook
import com.ensignenterprises.runner.core.friends.ShareChoice
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.friends.SigningKey
import com.ensignenterprises.runner.core.friends.cleaned
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.RecordingShelf
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.recording.SavedRun
import com.ensignenterprises.runner.core.sharing.PrivacyKey
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.time.Instant
import java.time.ZoneId
import java.util.UUID

/** This phone's own secrets. They stay on it, and never go into a backup. */
interface SecretStore {
    /** Null when there is none. Throws when there is one that can't be read. */
    @Throws(IOException::class)
    fun read(name: String): ByteArray?

    /** In one step, so a phone never loses the old one without having the new one. */
    @Throws(IOException::class)
    fun write(name: String, secret: ByteArray)

    fun remove(name: String)
}

/** What the group screens show. */
data class GroupsView(
    val isLoaded: Boolean = false,
    /** The phone's keys or files can't be read. The next look tries again. */
    val isLocked: Boolean = false,
    val isJoining: Boolean = false,
    /** What the owner is called. */
    val name: String = "",
    val groups: List<GroupState> = emptyList(),
    /** Who waits for the host, by group. */
    val waiting: Map<UUID, List<Waiting>> = emptyMap(),
    /** What went wrong the last time, by group. */
    val problems: Map<UUID, GroupProblem> = emptyMap(),
    /** What others have of the owner's, with the numbers they have. */
    val sent: Collection<SharedOuting> = emptyList(),
    /** What friends sent as a file, the newest day first. */
    val friends: List<SharedOuting> = emptyList(),
) {
    /** Null for different names. Before joining, suggest the name used for friends. */
    val commonName: String?
        get() {
            val names = groups.map { it.myName }.filter { it.isNotEmpty() }.distinct()
            return if (names.isEmpty()) name else names.singleOrNull()
        }

    fun group(id: UUID) = groups.firstOrNull { it.id == id }

    internal fun showing(book: SentBook) = copy(name = book.name, sent = book.shown, friends = book.friends)
}

/**
 * The groups this phone is in. Lives as long as the app does. Use it from one thread;
 * [scope] must run there too. The same as the iPhone app's `GroupsModel`.
 */
class GroupsModel(
    private val folder: File,
    private val door: GroupDoor,
    private val secrets: SecretStore,
    private val shelf: RecordingShelf,
    private val scope: CoroutineScope,
    private val files: CoroutineDispatcher,
) {
    private class Open(
        val keeper: GroupKeeper,
        /** Null when its key is missing. Then only another invite helps. */
        val client: GroupClient?,
        /** What an old one still says after its group was left doesn't count. */
        val number: UUID,
    )

    private val _view = MutableStateFlow(GroupsView())
    val view: StateFlow<GroupsView> = _view.asStateFlow()

    private val open = mutableMapOf<UUID, Open>()
    private val working = mutableSetOf<UUID>()

    /** Groups to look at again after what runs now. */
    private val again = mutableSetOf<UUID>()
    private val leaving = mutableSetOf<UUID>()

    /** What is still known about groups that were left. */
    private val past = mutableMapOf<UUID, GroupState>()

    /**
     * Groups that were left while their server was off. It hears it later. Each time
     * someone leaves has its own number: they can come back and leave again meanwhile.
     */
    private val goodbyes = mutableMapOf<UUID, UUID>()

    /** Groups whose file was damaged. */
    private val damaged = mutableSetOf<UUID>()

    private val _joined = MutableStateFlow<UUID?>(null)

    /** A group that was just joined, until its page shows. The page for joining can be gone by then. */
    val joined: StateFlow<UUID?> = _joined.asStateFlow()

    fun openedJoined() {
        _joined.value = null
    }

    private var keys: PhoneKeys? = null

    /** Without it, no map leaves the phone. */
    private var mapKey: PrivacyKey? = null
    private var book = SentBook()
    private val bookFile = SavedFile(File(folder, "sent.json"), SentBook.serializer())
    private val loading = Mutex()
    private val writing = Mutex()

    /** Only one at a time changes the key of a way to a group. */
    private val tunnels = Mutex()

    private class Loaded(val keys: PhoneKeys, val mapKey: PrivacyKey, val book: SentBook, val groups: List<GroupState>, val clients: Map<UUID, GroupClient>, val goodbyes: Set<UUID>, val damaged: Set<UUID>)

    /** Again later when it didn't work, such as when the phone's key store is busy. */
    suspend fun load(): Boolean = loading.withLock {
        if (keys != null) return true
        val loaded = try {
            withContext(files) { read() }
        } catch (_: IOException) {
            _view.update { it.copy(isLocked = true) }
            return false
        }
        book = loaded.book
        damaged += loaded.damaged
        for (state in loaded.groups) {
            if (state.leftOn != null) {
                past[state.id] = state
                if (state.id in loaded.goodbyes) goodbyes[state.id] = UUID.randomUUID()
            } else {
                show(state)
                open[state.id] = opened(state, loaded.clients[state.id])
                if (state.id !in loaded.clients) tell(state.id, GroupProblem.REMOVED)
            }
        }
        keys = loaded.keys
        mapKey = loaded.mapKey
        _view.update { it.copy(isLoaded = true, isLocked = false).showing(book) }
        true
    }

    @Throws(IOException::class)
    private fun read(): Loaded {
        // Once there is a group, a new key would make this phone someone else, or leave
        // what others locked for it unread.
        val isNew = !bookFile.exists && (!folder.exists() || folder.list()?.isEmpty() == true)
        val signing = secret("signing", isNew, { SigningKey.of(it) }) { SigningKey().let { it to it.saved } }
        val locking = secret("locking", isNew, { LockingKey.of(it) }) { LockingKey().let { it to it.saved } }
        val keys = PhoneKeys(signing, locking)
        // Missing in phones from before maps were sent. Then none with another one is out there.
        val mapKey = secret("map", true, { PrivacyKey.of(it) }) { PrivacyKey().let { it to it.saved } }
        val book = when (val saved = bookFile.read()) {
            is SavedFile.Content.Value -> saved.value
            SavedFile.Content.Missing -> SentBook()
            SavedFile.Content.Damaged -> {
                bookFile.setAside()
                // Saved at once: without a file, nobody would know that something is lost.
                SentBook(lostAt = Instant.now().toEpochMilli()).also(bookFile::write)
            }
        }
        val found = GroupKeeper.all(folder)
        val groups = found.groups
        val clients = groups.mapNotNull { state -> client(state, keys)?.let { state.id to it } }.toMap()
        val (left, current) = groups.partition { it.leftOn != null }
        // Each opens another one when it is needed.
        for (state in left) clients[state.id]?.close()
        return Loaded(keys, mapKey, book, groups, clients.filterKeys { id -> current.any { it.id == id } }, left.map { it.id }.filterTo(mutableSetOf()) { it in clients }, found.damaged)
    }

    private fun <T> secret(name: String, isNew: Boolean, of: (ByteArray) -> T?, make: () -> Pair<T, ByteArray>): T {
        val saved = secrets.read(name)
        if (saved != null) return of(saved) ?: throw IOException("The $name key is damaged")
        if (!isNew) throw IOException("The $name key is missing")
        val (new, bytes) = make()
        secrets.write(name, bytes)
        return new
    }

    // Opening

    @Throws(IOException::class)
    private fun client(state: GroupState, keys: PhoneKeys): GroupClient? {
        val secret = secrets.read(tunnel(state.id)) ?: return null
        return try {
            GroupClient(door.link(state.address, secret.decodeToString()), keys)
        } catch (_: IOException) {
            null
        }
    }

    private fun tunnel(id: UUID) = "tunnel-$id"

    private fun opened(state: GroupState, client: GroupClient?): Open {
        val number = UUID.randomUUID()
        // Changes come from any thread. What is there by then counts, so an older one can't be the last.
        val keeper = GroupKeeper(state, folder, files) { new ->
            scope.launch { open[new.id]?.takeIf { it.number == number }?.let { show(it.keeper.state) } }
        }
        return Open(keeper, client, number)
    }

    private fun show(state: GroupState) = _view.update { view ->
        val isKnown = view.group(state.id) != null
        view.copy(groups = if (isKnown) view.groups.map { if (it.id == state.id) state else it } else view.groups + state)
    }

    private fun tell(id: UUID, problem: GroupProblem?) =
        _view.update { it.copy(problems = if (problem == null) it.problems - id else it.problems + (id to problem)) }

    private fun list(id: UUID, waiting: List<Waiting>) = _view.update { it.copy(waiting = it.waiting + (id to waiting)) }

    private suspend fun remember(edit: (SentBook) -> SentBook) = writing.withLock {
        val new = edit(book)
        if (new != book) {
            withContext(files) { bookFile.write(new) }
            book = new
            _view.update { it.showing(new) }
        }
    }

    /**
     * Uses an invite, and returns the group's id. Throws a [GroupException]. It goes on
     * when the page for it closes: the server may have used the invite up already.
     */
    suspend fun join(invite: GroupInvite, called: String): UUID {
        if (view.value.isJoining) throw GroupException(GroupProblem.REFUSED)
        _view.update { it.copy(isJoining = true) }
        val (id, problem) = scope.async {
            try {
                enter(invite, called).also { _joined.value = it } to null
            } catch (problem: GroupException) {
                null to problem
            } finally {
                _view.update { it.copy(isJoining = false) }
            }
        }.await()
        return id ?: throw problem ?: GroupException(GroupProblem.BROKEN)
    }

    private suspend fun enter(invite: GroupInvite, called: String): UUID {
        val name = cleaned(called.replace('\n', ' '))
        val keys = if (load()) keys else null
        if (keys == null || name == null) throw GroupException(GroupProblem.STORAGE)
        try {
            remember { it.copy(name = name) }
        } catch (_: IOException) {
            throw GroupException(GroupProblem.STORAGE)
        }
        val secret: String
        val joined: GroupState
        try {
            val (made, public) = withContext(files) { door.newKey() }
            secret = made
            val link = withContext(files) { door.link(invite.address, secret) }
            joined = try {
                GroupClient.join(invite, name, public, link, keys)
            } finally {
                link.close()
            }
        } catch (_: IOException) {
            throw GroupException(GroupProblem.BROKEN)
        }
        val id = joined.id
        val client = try {
            GroupClient(withContext(files) { door.link(joined.address, secret) }, keys)
        } catch (_: IOException) {
            throw GroupException(GroupProblem.BROKEN)
        }
        var isKept = false
        try {
            enter(joined, client, secret)
            isKept = true
        } finally {
            if (!isKept) client.close()
        }
        return id
    }

    private suspend fun enter(joined: GroupState, client: GroupClient, secret: String) {
        val id = joined.id
        // Someone with a new key is another person, and starts from nothing.
        val before = view.value.group(id) ?: past[id]?.takeIf { it.me == joined.me }
        if (before != null) {
            // Someone came back. But anyone can make an invite that claims to be for
            // this group, to get what the owner shares there, or to make the phone lose
            // its way. So it has to be the same server, which has to know the new key
            // before that takes the old one's place.
            val isSame = id !in leaving && before.me == joined.me && before.address == joined.address && client.isKnown(id)
            if (!isSame) throw GroupException(GroupProblem.REFUSED)
        }
        if (id in leaving) throw GroupException(GroupProblem.REFUSED)
        // The same keeper, because two would overwrite each other's file. And what is
        // there now, because the owner can have left in the meantime.
        val old = open[id]
        val new = old?.let { Open(it.keeper, client, it.number) }
            ?: opened(
                when {
                    before != null -> view.value.group(id) ?: past[id] ?: joined
                    // Nobody knows what the owner had switched off here, so they choose again.
                    id in damaged -> joined.copy(choice = GroupState.Choice(run = null, hike = null))
                    else -> joined
                },
                client,
            )
        try {
            tunnels.withLock {
                // From here on the key is for the group, and not for saying goodbye.
                goodbyes -= id
                withContext(files) { secrets.write(tunnel(id), secret.encodeToByteArray()) }
            }
            if (before == null) new.keeper.save() else new.keeper.change { it.cameBack(joined.since, ZoneId.of(joined.zone)).copy(called = book.name) to Unit }
        } catch (_: IOException) {
            if (view.value.group(id) == null) tunnels.withLock { withContext(files) { secrets.remove(tunnel(id)) } }
            throw GroupException(GroupProblem.STORAGE)
        } catch (_: GroupKeeper.Retired) {
            throw GroupException(GroupProblem.REFUSED)
        }
        if (id in leaving) throw GroupException(GroupProblem.REFUSED)
        old?.client?.close()
        open[id] = new
        past -= id
        damaged -= id
        tell(id, null)
        show(new.keeper.state)
    }

    // Keeping up

    /** All at the same time, because one that doesn't answer takes a while. */
    suspend fun syncAll() {
        if (!load()) return
        for (id in goodbyes.keys.toList()) scope.launch { sayGoodbye(id) }
        view.value.groups.map { group -> scope.launch { run(group.id) } }.joinAll()
    }

    /** Asks who is there, takes out what came, and sends what is missing. */
    suspend fun sync(id: UUID) {
        if (!load()) return
        // On its own, because a page that closes must not stop it halfway.
        scope.launch { run(id) }.join()
    }

    private suspend fun run(id: UUID) {
        if (open[id] == null) return
        if (!working.add(id)) {
            again += id
            return
        }
        try {
            do {
                again -= id
                val group = open[id] ?: return
                val client = group.client ?: return tell(id, GroupProblem.REMOVED)
                val problem = try {
                    val waiting = client.look(group.keeper)
                    if (open[id]?.number == group.number) list(id, waiting)
                    if (group.keeper.state.isIn) {
                        withContext(files) { client.receive(group.keeper) }
                        mine(group.keeper.state)?.let { mine -> withContext(files) { client.send(mine, group.keeper) } }
                    }
                    null
                } catch (problem: GroupException) {
                    problem.problem
                }
                // It may have been left while this ran.
                if (open[id]?.number != group.number) return
                tell(id, problem)
                if (problem != null) return
            } while (id in again)
        } finally {
            working -= id
        }
    }

    /**
     * What a group should get of the owner's. Null when the phone can't remember what
     * others have. Then nothing goes out or is taken back.
     */
    private suspend fun mine(group: GroupState): GroupState.Mine? {
        val me = keys?.me ?: return null
        // One group with a map is enough, because all get the same numbers.
        val withMap = Activity.entries.filter { kind -> view.value.groups.any { it.isIn && it.showsMap(kind) } }
        val runs = withContext(files) { shelf.all() } ?: return GroupState.Mine(emptyList(), book.outings)
        var isAll = true
        val given = mutableListOf<Pair<SavedRun, SharedOuting>>()
        for (run in runs) {
            // The group may have a forgotten one under a name that is lost. It is taken
            // back there, because nobody could do that later.
            if (!group.covers(run.startedAt) || book.isForgotten(run)) continue
            val known = book.original(run)
            // Nobody would get it. Then its numbers don't have to be decided either.
            if (known == null && group.others.none { group.choice(it.id)[run.activity] != null }) continue
            val original = known?.outing ?: withContext(files) {
                val recording = shelf.item(UUID.fromString(run.id))?.recorder?.recording()
                if (recording == null) isAll = false
                recording?.let { made(it, run.activity in withMap, me) }
            }
            if (original != null) given += run to original
        }
        try {
            // Remembered before it leaves the phone.
            remember { given.fold(it) { book, (run, original) -> book.give(run, original) } }
        } catch (_: IOException) {
            return null
        }
        return GroupState.Mine(given.mapNotNull { (run) -> book.original(run) }, if (isAll) null else book.outings)
    }

    /** Everything there is to say about a run. Everybody gets a part of it. */
    private fun made(recording: RunRecording, withMap: Boolean, me: UUID, run: RunAnalysis = RunAnalysis(recording)) =
        SharedOuting.make(recording, run, SharedOuting.Person(me, book.name), SentBook.newID(), mapKey.takeIf { withMap })

    // Friends

    /** A run as it can go to a friend. It isn't sent yet. */
    class Parcel internal constructor(
        internal val run: SavedRun,
        /** What this is a part of. */
        internal val original: SharedOuting,
        val outing: SharedOuting,
        /** What it was made for. */
        val choice: ShareChoice,
        /** Meters of the run that the numbers leave out, around its start and finish. */
        val hidden: Double,
        /** Whether there is a map to choose. */
        val canShowMap: Boolean,
        /** Somebody has the whole numbers, which would tell what a map leaves out. */
        val isMapLocked: Boolean,
    )

    /** Null when the run can't be read, or the app lost what it sent of it before. */
    suspend fun parcel(run: SavedRun, choice: ShareChoice): Parcel? {
        if (!load()) return null
        val me = keys?.me ?: return null
        if (book.isForgotten(run)) return null
        val known = book.original(run)?.outing
        return withContext(files) {
            val recording = shelf.item(UUID.fromString(run.id))?.recorder?.recording() ?: return@withContext null
            val analysis = RunAnalysis(recording)
            val mapped = if (known == null) made(recording, true, me, analysis) else known
            val original = known ?: if (choice.map) mapped else made(recording, false, me, analysis)
            if (original == null) return@withContext null
            val whole = analysis.knownDistance ?: 0.0
            Parcel(
                run, original, original.showing(choice, SharedOuting.Person(me, book.name)), choice, hidden = (whole - (original.meters ?: whole)).coerceAtLeast(0.0),
                canShowMap = mapped?.hasMap == true, isMapLocked = known?.hasMap == false,
            )
        }
    }

    /** What the owner chose the last time they sent something to a friend. */
    fun lastChoice(activity: Activity) = book.choice(activity)

    /**
     * Makes the file to send, signed by the owner, and has it written. From then on the
     * run keeps its numbers for good: Android doesn't say whether the file went out. Null
     * when something can't be saved, or when a group got other numbers in the meantime.
     * Then the file must not go out.
     */
    suspend fun <T : Any> file(parcel: Parcel, called: String, write: suspend (String) -> T?): T? {
        val keys = keys ?: return null
        val name = cleaned(called.replace('\n', ' ')) ?: return null
        val text = withContext(files) { parcel.original.showing(parcel.choice, SharedOuting.Person(keys.me, name)).file(keys.signing) }
        val written = write(text) ?: return null
        try {
            remember { it.copy(name = name).choosing(parcel.choice, parcel.run.activity).give(parcel.run, parcel.original) }
        } catch (_: IOException) {
            return null
        }
        return written.takeIf { book.original(parcel.run)?.outing == parcel.original }
    }

    enum class FileProblem { UNREADABLE, OWN, STORAGE }

    /** Adds what a friend sent, and says which one it is, or what is wrong. */
    suspend fun open(file: String): Pair<SharedOuting.Key?, FileProblem?> {
        val me = (if (load()) keys?.me else null) ?: return null to FileProblem.STORAGE
        val outing = withContext(files) { SharedOuting.read(file) } ?: return null to FileProblem.UNREADABLE
        if (outing.by.id == me) return null to FileProblem.OWN
        var isRight = false
        try {
            remember { book -> book.adding(outing, me).also { isRight = it != null } ?: book }
        } catch (_: IOException) {
            return null to FileProblem.STORAGE
        }
        return if (isRight) outing.key to null else null to FileProblem.UNREADABLE
    }

    suspend fun removeFriends(key: SharedOuting.Key) {
        try {
            remember { it.removing(key) }
        } catch (_: IOException) {
            // It is still in the list, which says enough.
        }
    }

    /** Does something for the host or a member, and looks at the group again. */
    private suspend fun act(id: UUID, action: suspend (GroupClient) -> Unit) = scope.launch {
        val group = open[id] ?: return@launch
        val client = group.client ?: return@launch tell(id, GroupProblem.REMOVED)
        val problem = try {
            action(client)
            val waiting = client.look(group.keeper)
            if (open[id]?.number == group.number) list(id, waiting)
            null
        } catch (problem: GroupException) {
            problem.problem
        }
        if (open[id]?.number == group.number) tell(id, problem)
    }.join()

    suspend fun approve(person: UUID, id: UUID) = act(id) { it.approve(person) }

    suspend fun remove(person: UUID, id: UUID) = act(id) { it.remove(person) }

    suspend fun rename(id: UUID, name: String) {
        val new = cleaned(name.replace('\n', ' ')) ?: return
        act(id) { it.rename(new) }
    }

    /**
     * The owner has another name now, in every group and for friends. A group that doesn't
     * answer hears it later. False when the phone can't save it, or it is no name.
     */
    suspend fun callMe(called: String): Boolean {
        val name = cleaned(called.replace('\n', ' ')) ?: return false
        try {
            remember { it.copy(name = name) }
        } catch (_: IOException) {
            return false
        }
        val ids = open.keys.toList()
        // One that couldn't be saved says so, and another look would hide that.
        val saved = ids.filter { id -> change(id) { it.copy(called = name) } }
        saved.map { scope.launch { look(it) } }.joinAll()
        return saved.size == ids.size
    }

    /** Only who is there and who waits, for a page that shows that. */
    suspend fun look(id: UUID) = act(id) {}

    /** A link for one more person, or null when it didn't work. */
    suspend fun invite(id: UUID): String? = try {
        open[id]?.client?.invite(minutes = 60)?.also { tell(id, null) }
    } catch (problem: GroupException) {
        // Three can be open at a time.
        tell(id, problem.problem)
        null
    }

    /**
     * Leaves a group. It is over on this phone at once, and the server hears it as soon
     * as it answers. False when the phone couldn't save that.
     */
    suspend fun leave(id: UUID): Boolean = scope.async {
        val shown = view.value.group(id) ?: return@async true
        if (!leaving.add(id)) return@async false
        try {
            // First, so that what still runs can't send more or bring the group back.
            val left = open.remove(id)
            left?.keeper?.retire()
            val state = (left?.keeper?.state ?: shown).left(SharedOuting.day(Instant.now()))
            try {
                withContext(files) { GroupKeeper.save(state, folder) }
            } catch (_: IOException) {
                // It stays when there is no room, and the owner can try again.
                if (left != null) open[id] = opened(left.keeper.state, left.client)
                tell(id, GroupProblem.STORAGE)
                return@async false
            }
            left?.client?.close()
            past[id] = state
            _view.update { it.copy(groups = it.groups.filter { group -> group.id != id }, waiting = it.waiting - id, problems = it.problems - id) }
            goodbyes[id] = UUID.randomUUID()
            scope.launch { sayGoodbye(id) }
            true
        } finally {
            leaving -= id
        }
    }.await()

    /**
     * Asks the server of a group that was left to forget this phone. It tries for a
     * week, each time the app opens.
     */
    private suspend fun sayGoodbye(id: UUID) {
        val keys = keys ?: return
        val state = past[id] ?: return
        val number = goodbyes[id] ?: return
        val client = try {
            // Never with the key of someone who is back by now.
            tunnels.withLock { if (goodbyes[id] == number) withContext(files) { client(state, keys) } else return }
        } catch (_: IOException) {
            return
        }
        val isDone = try {
            client?.remove(state.me)
            true
        } catch (problem: GroupException) {
            val weekAgo = SharedOuting.day(Instant.now().minusSeconds(7 * 86_400))
            problem.problem != GroupProblem.UNREACHABLE || state.leftOn.orEmpty() < weekAgo
        } finally {
            client?.close()
        }
        // The owner may be back by now, with another key.
        if (isDone) tunnels.withLock { if (goodbyes.remove(id, number)) withContext(files) { secrets.remove(tunnel(id)) } }
    }

    /** The owner chose something. It counts from the next time things go out. False when it couldn't be saved. */
    suspend fun change(id: UUID, edit: (GroupState) -> GroupState): Boolean {
        try {
            open[id]?.keeper?.change { edit(it) to Unit }
        } catch (_: IOException) {
            tell(id, GroupProblem.STORAGE)
            return false
        } catch (_: GroupKeeper.Retired) {
            // Nobody is there to choose for.
        }
        return true
    }
}
