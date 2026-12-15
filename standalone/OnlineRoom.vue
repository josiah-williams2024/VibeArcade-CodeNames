<script setup lang="ts">
import type { RealtimeChannel, SupabaseClient } from '@supabase/supabase-js';
import { computed, onUnmounted, ref, watch } from 'vue';

import { endTurn, newGame, reveal } from '@/game/game';
import type { GameState, Identity, Team } from '@/game/game';
import { publicBoard } from '@/game/room-state';
import CodenamesGame from '../resources/js/components/CodenamesGame.vue';

type Seat =
    'red-spymaster' | 'red-operative' | 'blue-spymaster' | 'blue-operative' | 'spectator';
type Member = { user_id: string; seat: Seat };
type Clue = { team: Team; word: string; number: number; turn: number };
type Snapshot = {
    board: ReturnType<typeof publicBoard> | null;
    clue: Clue | null;
    history: Clue[];
    round: number;
    version: number;
    seats: Seat[];
};

const props = defineProps<{
    client: SupabaseClient;
    playerId: string;
    invite: string;
}>();
const emit = defineEmits<{ local: [] }>();
const guestSeats = [
    'red-operative',
    'blue-spymaster',
    'blue-operative',
] as const;
const requiredSeats = ['red-spymaster', ...guestSeats] as const;
const joinSeats = [...guestSeats, 'spectator'] as const;
const seat = ref<Seat>();
const requestedSeat = ref<(typeof joinSeats)[number]>('red-operative');
const inviteToken = ref(props.invite);
const inviteLink = ref('');
const copyStatus = ref('');
const inviteInput = ref<HTMLInputElement>();
const busy = ref(false);
const notice = ref('');
const snapshot = ref<Snapshot>();
const key = ref<Identity[]>([]);
const clueInput = ref('');
const clueNumber = ref(1);
const announcement = ref<Clue>();
const showKey = ref(true);
const spectator = computed(() => seat.value === 'spectator');
const actionChannelReady = ref(false);
const actionNotice = ref('');
const seats = computed(() => snapshot.value?.seats ?? []);
const readyToStart = computed(() =>
    requiredSeats.every((role) => seats.value.includes(role)) ||
    (seats.value.filter(role => role !== 'spectator').length === 2 &&
        seats.value.some(role => role.endsWith('-operative'))),
);
const host = computed(() => seat.value === 'red-spymaster');
const spy = computed(() => seat.value?.endsWith('-spymaster') ?? false);
const teamLabel = computed(() => seat.value?.startsWith('red-') ? 'Red team' : 'Blue team');
const roleLabel = computed(() => spy.value ? 'Spymaster' : 'Operative');
const board = computed(() => snapshot.value?.board);
const active = computed(
    () =>
        !!board.value &&
        !board.value.winner &&
        (board.value.cooperative ? !!seat.value && !spectator.value : seat.value?.startsWith(board.value.currentTeam)),
);

const subscriptions: RealtimeChannel[] = [];
const listened = new Set<string>();
let roomId = '';
let publicChannel: RealtimeChannel | undefined;
let keyChannel: RealtimeChannel | undefined;
let actionChannel: RealtimeChannel | undefined;
let timer: number | undefined;
let members: Member[] = [];
let game: GameState | undefined;
let clue: Clue | null = null;
let history: Clue[] = [];
let round = 0;
let version = 0;
let refreshing = false;
let lastSnapshotAt = 0;
let clueTimer: number | undefined;

function channel(suffix: string): RealtimeChannel {
    const connection = props.client.channel(`codenames:${roomId}:${suffix}`, {
        config: { private: true, broadcast: { ack: true } },
    });
    subscriptions.push(connection);

    return connection;
}

function send(
    connection: RealtimeChannel | undefined,
    event: string,
    payload: object,
) {
    if (connection?.state === 'joined') {
        return connection.send({ type: 'broadcast', event, payload });
    }
}

function publish(): void {
    const view = {
        board: game ? publicBoard(game) : null,
        clue,
        history,
        round,
        version,
        seats: members.map((member) => member.seat),
    };
    snapshot.value = view;
    void send(publicChannel, 'snapshot', view);

    if (game) {
        key.value = game.cards.map((card) => card.identity);
        void send(keyChannel, 'key', { identities: key.value });
    }
}

function applyAction(actor: Seat, action: unknown): void {
    if (
        !game ||
        game.winner ||
        !(game.cooperative ? actor !== 'spectator' : actor.startsWith(game.currentTeam)) ||
        typeof action !== 'object' ||
        !action
    ) {
        return;
    }

    const command = action as {
        kind?: unknown;
        value?: unknown;
        version?: unknown;
    };

    if (command.version !== version) {
        return;
    }

    const previous = game;

    if (
        command.kind === 'clue' &&
        actor.endsWith('-spymaster') &&
        !clue &&
        typeof command.value === 'string'
    ) {
        const parts = /^(.+) (-?\d+)$/.exec(command.value.trim());

        if (!parts) {
return;
}

        clue = { team: game.currentTeam, word: parts[1], number: Number(parts[2]), turn: history.length + 1 };
        history = [...history, clue];
    } else if (
        command.kind === 'guess' &&
        actor.endsWith('-operative') &&
        clue &&
        typeof command.value === 'number' &&
        Number.isInteger(command.value)
    ) {
        game = reveal(game, command.value);

        if (game === previous) {
            return;
        }
    } else if (
        command.kind === 'pass' &&
        actor.endsWith('-operative') &&
        clue
    ) {
        game = endTurn(game);
    } else {
        return;
    }

    if (previous.currentTeam !== game.currentTeam || (game.cooperative && (
        command.kind === 'pass' ||
        (command.kind === 'guess' && typeof command.value === 'number' &&
            previous.cards[command.value]?.identity === 'neutral')
    ))) {
        clue = null;
    }

    version++;
    publish();
}

async function refreshLobby(): Promise<void> {
    if (refreshing) {
        return;
    }

    refreshing = true;
    const requestedRound = round;

    try {
        const { data, error } = await props.client.rpc(
            'codenames_room_roster',
            {
                target_room: roomId,
            },
        );

        if (error) {
            throw error;
        }

        if (requestedRound !== round) {
return;
}

        members = data as Member[];

        for (const member of members) {
            if (
                member.user_id === props.playerId ||
                listened.has(member.user_id)
            ) {
                continue;
            }

            listened.add(member.user_id);
            channel(`action:${member.user_id}`)
                .on('broadcast', { event: 'action' }, ({ payload }) => {
                    const actor = members.find(({ user_id }) => user_id === member.user_id);

                    if (actor) {
applyAction(actor.seat, payload);
}
                })
                .subscribe();
        }

        publish();
    } catch {
        notice.value = 'Could not refresh the room. Retrying…';
    } finally {
        refreshing = false;
    }
}

function connectRoom(): void {
    publicChannel = channel('board')
        .on('broadcast', { event: 'snapshot' }, ({ payload }) => {
            if (host.value) {
                return;
            }

            const next = payload as Snapshot;

            if (next.version >= (snapshot.value?.version ?? 0)) {
                snapshot.value = next;
                lastSnapshotAt = Date.now();
                notice.value = '';
            }
        })
        .subscribe((status) => {
            if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') {
                notice.value =
                    'Could not connect to room updates. Check Realtime permissions.';
            }
        });

    if (host.value) {
        void refreshLobby();
        timer = window.setInterval(() => void refreshLobby(), 2500);
    } else {
        actionChannel = channel(`action:${props.playerId}`).subscribe(
            (status) => {
                actionChannelReady.value = status === 'SUBSCRIBED';

                if (status === 'SUBSCRIBED') {
                    actionNotice.value = '';
                } else if (status === 'CHANNEL_ERROR') {
                    actionNotice.value =
                        'The move channel could not connect. Reload the invite to rejoin.';
                } else if (status === 'TIMED_OUT' || status === 'CLOSED') {
                    actionNotice.value =
                        'The move channel disconnected. Waiting to reconnect…';
                }
            },
        );
        lastSnapshotAt = Date.now();
        timer = window.setInterval(() => {
            if (Date.now() - lastSnapshotAt > 10000) {
                notice.value =
                    'Waiting for the host. Keep the host’s game tab open.';
            }
        }, 2500);
    }
}

async function enterRoom(create: boolean): Promise<void> {
    if (busy.value || roomId) {
        return;
    }

    busy.value = true;
    notice.value = '';

    try {
        const result = create
            ? await props.client.rpc('create_codenames_room')
            : await props.client.rpc('join_codenames_room', {
                  invite_token: inviteToken.value.trim(),
                  requested_seat: requestedSeat.value,
              });

        if (result.error || !result.data?.[0]) {
            if (result.error?.code === '23505') {
                notice.value =
                    'That spymaster seat is taken. Choose another role.';

                return;
            }

            if (result.error?.message === 'Codenames room is full') {
                notice.value = 'This room is full (8 players).';

                return;
            }

            if (result.error?.message === 'Match in progress. Join as a spectator.') {
                notice.value = result.error.message;

                return;
            }

            if (
                result.error?.message ===
                'Remaining seats are reserved for vacant roles'
            ) {
                notice.value = 'Choose a role that still needs a player.';

                return;
            }

            throw result.error ?? new Error('Room unavailable');
        }

        const room = result.data[0];

        if (!create && room.seat === 'red-spymaster') {
            notice.value =
                'You host this room. Return to the tab that created it, or create a new room.';

            return;
        }

        roomId = room.room_id;
        seat.value = create ? 'red-spymaster' : room.seat;

        if (!create) {
requestedSeat.value = room.seat;
}

        if (create) {
            const url = new URL(window.location.href);
            url.searchParams.set('room', room.invite_token);
            inviteLink.value = url.href;
        }

        connectRoom();
    } catch {
        notice.value = create
            ? 'Could not create a room. Check that the Supabase migration is applied.'
            : 'Could not join that room. Check the invite and try again.';
    } finally {
        busy.value = false;
    }
}

async function copyInvite(): Promise<void> {
    try {
        await navigator.clipboard.writeText(inviteLink.value);
        copyStatus.value = 'Invite link copied to clipboard.';
    } catch {
        inviteInput.value?.focus();
        inviteInput.value?.select();
        copyStatus.value =
            'Clipboard unavailable. Copy the selected link manually.';
    }
}

watch([() => snapshot.value?.round, () => !!board.value, spy], ([match, playing, isSpy]) => {
    if (keyChannel) {
void props.client.removeChannel(keyChannel);
}

    keyChannel = undefined;

    if (!host.value) {
key.value = [];
}

    if (!match || !playing || !isSpy) {
return;
}

    keyChannel = channel(`key:${match}`)
        .on('broadcast', { event: 'key' }, ({ payload }) => {
            if (snapshot.value?.round === match && board.value && spy.value) {
                key.value = payload.identities as Identity[];
            }
        })
        .subscribe();
});

watch([() => snapshot.value?.round, () => snapshot.value?.clue?.turn], () => {
    window.clearTimeout(clueTimer);
    announcement.value = snapshot.value?.clue ?? undefined;
    clueInput.value = '';

    if (announcement.value) {
        clueTimer = window.setTimeout(() => {
            announcement.value = undefined;
}, 4500);
    }
});

watch(() => snapshot.value?.round, () => {
    showKey.value = true;
});

async function changeSeat(): Promise<void> {
    busy.value = true;

    try {
        const { error } = await props.client.rpc('switch_codenames_seat', {
            target_room: roomId,
            requested_seat: requestedSeat.value,
        });

        if (error) {
throw error;
}

        seat.value = requestedSeat.value;
        notice.value = '';
    } catch {
        notice.value = 'Could not switch roles. That role may be full or the match may have started.';
    } finally {
        busy.value = false;
    }
}

async function start(): Promise<void> {
    if (!host.value || game || !readyToStart.value || busy.value) {
        return;
    }

    busy.value = true;
    const { data, error } = await props.client.rpc('set_codenames_round', { target_room: roomId, playing: true });
    busy.value = false;

    if (error) {
        notice.value = 'Could not start. Check the player roles and try again.';

        return;
    }

    round = data.round;
    members = data.members;
    game = newGame({ cooperative: data.cooperative });
    version++;
    publish();
}

async function playAgain(): Promise<void> {
    if (!host.value || !game?.winner || busy.value) {
return;
}

    busy.value = true;
    const { error } = await props.client.rpc('set_codenames_round', { target_room: roomId, playing: false });
    busy.value = false;

    if (error) {
        notice.value = 'Could not reopen the lobby. Try again.';

        return;
    }

    game = undefined;
    key.value = [];
    clue = null;
    history = [];
    version++;
    publish();
}

async function act(kind: string, value?: string | number): Promise<void> {
    if (spectator.value) {
return;
}

    const action = { kind, value, version: snapshot.value?.version };

    if (host.value && seat.value) {
        applyAction(seat.value, action);

        return;
    }

    if (!actionChannelReady.value) {
        return;
    }

    actionNotice.value = '';

    try {
        if ((await send(actionChannel, 'action', action)) !== 'ok') {
            actionNotice.value =
                'Supabase did not confirm your move. Check the board before trying again.';
        }
    } catch {
        actionNotice.value =
            'The connection failed while sending your move. Check the board before trying again.';
    }
}

onUnmounted(() => {
    window.clearTimeout(clueTimer);
    window.clearInterval(timer);

    for (const subscription of subscriptions) {
        void props.client.removeChannel(subscription);
    }
});
</script>

<template>
    <section v-if="!board" class="room-shell">
        <div class="room-card">
        <p class="room-eyebrow">PRIVATE ROOM</p>
        <h1>{{ seat ? 'Codenames lobby' : 'Play Codenames together' }}</h1>
        <p v-if="!seat" class="room-intro">Create a room for your crew or join with an invite code.</p>
        <template v-if="!seat">
            <div class="room-actions">
                <button
                    v-if="!invite"
                    type="button"
                    :disabled="busy"
                    @click="emit('local')"
                >
                    Host locally
                </button>
                <button type="button" :disabled="busy" @click="enterRoom(true)">
                    Create Room
                </button>
            </div>
            <form
                class="join-form"
                @submit.prevent="enterRoom(false)"
            >
                <label
                    >Invite code
                    <input
                        v-model="inviteToken"
                        required
                    class="room-input"
                /></label>
                <label
                    >Seat
                    <select
                        v-model="requestedSeat"
                        class="room-input"
                    >
                        <option v-for="option in joinSeats" :key="option" :value="option">
                            {{ option === 'spectator' ? 'Spectator (party display)' : option }}
                        </option>
                    </select>
                </label>
                <button type="submit" :disabled="busy">Join Room</button>
            </form>
        </template>
        <template v-else>
            <div class="lobby-status">
            <p class="seat-status">{{ spectator ? 'Spectator' : `You’re on the ${teamLabel} · ${roleLabel}` }}</p>
            <div v-if="inviteLink" class="invite-box">
                <input
                    ref="inviteInput"
                    :value="inviteLink"
                    aria-label="Room invite link"
                    readonly
                    class="room-input invite-input"
                    title="Click to copy invite link"
                    @click="copyInvite"
                    @keydown.enter.prevent="copyInvite"
                />
                <button
                    type="button"
                    class="room-button"
                    @click="copyInvite"
                >
                    Copy link
                </button>
                <p role="status" class="copy-status">
                    {{ copyStatus }}
                </p>
            </div>
            <template v-if="!board">
                <p class="players-count">Players seated: {{ seats.filter(role => role !== 'spectator').length }} / 8</p>
                <form v-if="!host && snapshot" class="room-actions" @submit.prevent="changeSeat">
                    <select v-model="requestedSeat" aria-label="New role">
                        <option v-for="option in joinSeats" :key="option" :value="option">{{ option }}</option>
                    </select>
                    <button :disabled="busy || requestedSeat === seat">Switch role</button>
                </form>
                <ul class="seat-counts">
                    <li v-for="role in requiredSeats" :key="role">
                        {{ role }}:
                        {{
                            seats.filter((memberSeat) => memberSeat === role)
                                .length
                        }}
                    </li>
                </ul>
                <p>
                    Play co-op with one spymaster and one operative, or fill all four roles for a team match.
                </p>
                <button
                    v-if="host"
                    type="button"
                    :disabled="busy || !readyToStart"
                    @click="start"
                >
                    Start match
                </button>
            </template>
            </div>
        </template>
        <p v-if="notice" role="status" class="room-notice">{{ notice }}</p>
        <p v-if="actionNotice" role="status">{{ actionNotice }}</p>
        <p v-else-if="seat && !host && !spectator && !actionChannelReady" role="status">
            Connecting to the move channel…
        </p>
        </div>
    </section>
    <CodenamesGame
        v-else
        :room="{
            board,
            key,
            spymaster: spy && showKey && !board.winner,
            canGuess:
                actionChannelReady && !!active && !spy && !!snapshot?.clue,
            spectator,
            history: snapshot?.history ?? [],
        }"
        @reveal="act('guess', $event)"
        @pass="act('pass')"
    >
        <template #room-status>
            <div class="mb-2 flex flex-wrap items-center gap-2">
                <p
                    class="rounded-md px-3 py-1.5 text-sm font-bold"
                    :class="spectator || board.cooperative ? 'bg-white text-stone-900' : teamLabel === 'Red team' ? 'bg-red-50 text-red-900' : 'bg-blue-50 text-blue-900'"
                >
                    {{ spectator ? 'Spectator' : board.cooperative ? `You · ${roleLabel}` : `You · ${teamLabel} · ${roleLabel}` }}
                </p>
                <button
                    v-if="spy && !board.winner"
                    type="button"
                    class="rounded-md border-2 border-white bg-stone-950 px-3 py-1.5 text-sm font-bold text-white shadow-md hover:bg-stone-800 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-white"
                    @click="showKey = !showKey"
                >
                    {{ showKey ? 'Hide Spy View' : 'Show Spy View' }}
                </button>
            </div>
            <button v-if="host && board.winner" type="button" :disabled="busy" class="rounded bg-white px-4 py-2 font-semibold text-stone-900" @click="playAgain">
                Play again
            </button>
            <p v-if="notice || actionNotice" role="status">{{ notice || actionNotice }}</p>
            <div v-if="snapshot?.clue">
                <p>Clue: {{ snapshot.clue.word }} · {{ snapshot.clue.number }}</p>
                <p v-if="active && !spy" class="mt-1 text-base font-bold">Tap a card to guess</p>
            </div>
            <form
                v-else-if="active && spy && !board.winner"
                class="flex flex-wrap gap-2"
                novalidate
                @submit.prevent="act('clue', `${clueInput.trim()} ${Math.trunc(Number(clueNumber) || 1)}`)"
            >
                <input
                    v-model="clueInput"
                    aria-label="Clue"
                    maxlength="60"
                    class="rounded bg-white p-2 text-stone-900"
                    placeholder="Enter a clue"
                />
                <input v-model.number="clueNumber" type="number" aria-label="Clue number" class="w-16 rounded bg-white p-2 text-stone-900" />
                <button
                    type="submit"
                    class="rounded-md bg-stone-950 px-4 py-2 font-bold text-white shadow-md hover:bg-stone-800 disabled:opacity-50"
                    :disabled="!host && !actionChannelReady"
                >
                    Give clue
                </button>
            </form>
            <p v-else-if="!board.winner">Waiting for a clue.</p>
        </template>
    </CodenamesGame>
    <aside v-if="announcement" class="clue-popup" :class="announcement.team" aria-label="New clue">
        <p role="status">{{ board?.cooperative ? 'New clue' : `${announcement.team} clue` }}: <strong>{{ announcement.word }} · {{ announcement.number }}</strong></p>
        <button type="button" @click="announcement = undefined">Dismiss</button>
    </aside>
</template>

<style scoped>
.clue-popup { position: fixed; z-index: 10; top: 1rem; left: 50%; transform: translateX(-50%); width: min(90vw, 26rem); padding: 1rem; border-radius: 1rem; color: white; text-align: center; box-shadow: 0 8px 30px #0005; overflow-wrap: anywhere; }
.clue-popup.red { background: #9f1239; }
.clue-popup.blue { background: #1e40af; }
.clue-popup strong { display: block; font-size: 1.75rem; }
.clue-popup button { margin-top: .5rem; padding: .25rem .75rem; border: 1px solid white; border-radius: .5rem; }
.room-shell { min-height: 100vh; padding: 24px; display: grid; place-items: center; background: radial-gradient(circle at 50% 10%, #f2f3fa, #f8f7f4 60%); color: #252337; }
.room-card { width: min(720px, 100%); padding: 38px; border: 1px solid #dfdbe5; border-radius: 26px; background: rgb(255 255 255 / 90%); box-shadow: 0 25px 70px rgb(53 45 85 / 12%); }
.room-eyebrow { margin: 0; color: #6c5ba4; font-size: 10px; font-weight: 850; letter-spacing: .18em; }.room-card h1 { margin: 8px 0; font-size: clamp(30px, 5vw, 48px); letter-spacing: -.05em; }.room-intro { margin: 0 0 26px; color: #716b7b; }
.room-card button { border: 1px solid #d5d0dc; border-radius: 11px; background: white; padding: 11px 16px; color: #393348; font-weight: 800; cursor: pointer; }.room-card button:hover:not(:disabled) { background: #f4f1fb; }.room-card button:disabled { cursor: wait; opacity: .5; }
.room-actions { display: flex; flex-wrap: wrap; gap: 12px; margin: 24px 0 4px; }
.join-form { display: grid; grid-template-columns: minmax(0, 1fr) 180px auto; align-items: end; gap: 12px; margin-top: 18px; }.join-form label { display: grid; gap: 7px; color: #5b5568; font-size: 11px; font-weight: 800; letter-spacing: .06em; }.room-input { width: 100%; border: 1px solid #d5d0dc; border-radius: 10px; background: #fff; padding: 12px; color: #252337; font: inherit; }.invite-input { min-width: 0; }.room-button { white-space: nowrap; }.room-notice { margin: 18px 0 0; border-radius: 10px; background: #fff0ef; padding: 11px 13px; color: #a23842; font-size: 13px; }
.lobby-status { display: grid; gap: 16px; margin-top: 24px; }.seat-status, .players-count { margin: 0; font-size: 16px; font-weight: 750; }.invite-box { display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: 10px; }.copy-status { grid-column: 1 / -1; margin: 0; color: #716b7b; font-size: 12px; }.seat-counts { display: grid; gap: 7px; margin: 0; padding: 14px 16px; border: 1px solid #ebe7ef; border-radius: 12px; background: #faf9fc; list-style: none; color: #625c6b; font-size: 14px; }
@media (max-width: 620px) { .room-card { padding: 26px 18px; }.join-form { grid-template-columns: 1fr; }.join-form button { width: 100%; } }
</style>
