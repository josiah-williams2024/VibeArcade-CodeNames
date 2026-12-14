<script setup lang="ts">
import type { RealtimeChannel, SupabaseClient } from '@supabase/supabase-js';
import { computed, onUnmounted, ref } from 'vue';

import { endTurn, newGame, reveal } from '@/game/game';
import type { GameState, Identity } from '@/game/game';
import { publicBoard } from '@/game/room-state';
import CodenamesGame from '../resources/js/components/CodenamesGame.vue';

type Seat =
    'red-spymaster' | 'red-operative' | 'blue-spymaster' | 'blue-operative';
type Member = { user_id: string; seat: Seat };
type Snapshot = {
    board: ReturnType<typeof publicBoard> | null;
    clue: string;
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
const seat = ref<Seat>();
const requestedSeat = ref<(typeof guestSeats)[number]>('red-operative');
const inviteToken = ref(props.invite);
const inviteLink = ref('');
const copyStatus = ref('');
const inviteInput = ref<HTMLInputElement>();
const busy = ref(false);
const notice = ref('');
const snapshot = ref<Snapshot>();
const key = ref<Identity[]>([]);
const clueInput = ref('');
const actionChannelReady = ref(false);
const actionNotice = ref('');
const seats = computed(() => snapshot.value?.seats ?? []);
const readyToStart = computed(() =>
    requiredSeats.every((role) => seats.value.includes(role)),
);
const host = computed(() => seat.value === 'red-spymaster');
const spy = computed(() => seat.value?.endsWith('-spymaster') ?? false);
const board = computed(() => snapshot.value?.board);
const hostPreview = ref<ReturnType<typeof publicBoard>>();
const displayedBoard = computed(() => board.value ?? hostPreview.value);
const active = computed(
    () =>
        !!board.value &&
        !board.value.winner &&
        seat.value?.startsWith(board.value.currentTeam),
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
let preparedGame: GameState | undefined;
let clue = '';
let version = 0;
let refreshing = false;
let lastSnapshotAt = 0;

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
        !actor.startsWith(game.currentTeam) ||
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
        typeof command.value === 'string' &&
        command.value.trim() &&
        command.value.length <= 60
    ) {
        clue = command.value.trim();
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

    if (previous.currentTeam !== game.currentTeam) {
        clue = '';
    }

    version++;
    publish();
}

async function refreshLobby(): Promise<void> {
    if (refreshing) {
        return;
    }

    refreshing = true;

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
                    applyAction(member.seat, payload);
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

    if (spy.value) {
        keyChannel = channel('key')
            .on('broadcast', { event: 'key' }, ({ payload }) => {
                key.value = payload.identities as Identity[];
            })
            .subscribe();
    }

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

        if (create) {
            preparedGame = newGame();
            hostPreview.value = publicBoard(preparedGame);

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

function start(): void {
    if (!host.value || game || !preparedGame || !readyToStart.value) {
        return;
    }

    game = preparedGame;
    preparedGame = undefined;
    hostPreview.value = undefined;
    version++;
    publish();
}

async function act(kind: string, value?: string | number): Promise<void> {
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
    window.clearInterval(timer);

    for (const subscription of subscriptions) {
        void props.client.removeChannel(subscription);
    }
});
</script>

<template>
    <section class="room-shell">
        <div class="room-card">
        <p class="room-eyebrow">PRIVATE ROOM</p>
        <h1>Play Codenames together</h1>
        <p class="room-intro">Create a room for your crew or join with an invite code.</p>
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
                        <option v-for="option in guestSeats" :key="option">
                            {{ option }}
                        </option>
                    </select>
                </label>
                <button type="submit" :disabled="busy">Join Room</button>
            </form>
        </template>
        <template v-else>
            <div class="lobby-status">
            <p class="seat-status">Your seat: {{ seat }}</p>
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
                <p class="players-count">Players seated: {{ seats.length }} / 8</p>
                <ul class="seat-counts">
                    <li v-for="role in requiredSeats" :key="role">
                        {{ role }}:
                        {{
                            seats.filter((memberSeat) => memberSeat === role)
                                .length
                        }}
                    </li>
                </ul>
                <p v-if="!readyToStart">
                    Start with at least four players, including one spymaster
                    and one operative on each team.
                </p>
                <button
                    v-if="host"
                    type="button"
                    :disabled="!readyToStart"
                    @click="start"
                >
                    Start match
                </button>
            </template>
            </div>
        </template>
        <p v-if="notice" role="status" class="room-notice">{{ notice }}</p>
        <p v-if="actionNotice" role="status">{{ actionNotice }}</p>
        <p v-else-if="seat && !host && !actionChannelReady" role="status">
            Connecting to the move channel…
        </p>
        </div>
    </section>
    <CodenamesGame
        v-if="displayedBoard"
        :room="{
            board: displayedBoard,
            key,
            spymaster: !!board && spy,
            canGuess:
                actionChannelReady && !!active && !spy && !!snapshot?.clue,
            waiting: !board,
        }"
        @reveal="act('guess', $event)"
        @pass="act('pass')"
    >
        <template #room-status>
            <p v-if="!board">
                The board is ready. Start the match when both teams are seated.
            </p>
            <p v-else-if="snapshot?.clue">Clue: {{ snapshot.clue }}</p>
            <form
                v-else-if="active && spy"
                class="flex flex-wrap gap-2"
                @submit.prevent="act('clue', clueInput)"
            >
                <input
                    v-model="clueInput"
                    aria-label="Clue and number"
                    maxlength="60"
                    required
                    class="rounded bg-white p-2 text-stone-900"
                    placeholder="Clue and number"
                />
                <button
                    type="submit"
                    class="text-stone-900"
                    :disabled="!host && !actionChannelReady"
                >
                    Give clue
                </button>
            </form>
            <p v-else-if="!board.winner">Waiting for a clue.</p>
        </template>
    </CodenamesGame>
    <CodenamesGame v-if="!seat && !invite" />
</template>

<style scoped>
.room-shell { min-height: 100vh; padding: 24px; display: grid; place-items: center; background: radial-gradient(circle at 50% 10%, #f2f3fa, #f8f7f4 60%); color: #252337; }
.room-card { width: min(720px, 100%); padding: 38px; border: 1px solid #dfdbe5; border-radius: 26px; background: rgb(255 255 255 / 90%); box-shadow: 0 25px 70px rgb(53 45 85 / 12%); }
.room-eyebrow { margin: 0; color: #6c5ba4; font-size: 10px; font-weight: 850; letter-spacing: .18em; }.room-card h1 { margin: 8px 0; font-size: clamp(30px, 5vw, 48px); letter-spacing: -.05em; }.room-intro { margin: 0 0 26px; color: #716b7b; }
.room-card button { border: 1px solid #d5d0dc; border-radius: 11px; background: white; padding: 11px 16px; color: #393348; font-weight: 800; cursor: pointer; }.room-card button:hover:not(:disabled) { background: #f4f1fb; }.room-card button:disabled { cursor: wait; opacity: .5; }
.room-actions { display: flex; flex-wrap: wrap; gap: 12px; margin: 24px 0 4px; }
.join-form { display: grid; grid-template-columns: minmax(0, 1fr) 180px auto; align-items: end; gap: 12px; margin-top: 18px; }.join-form label { display: grid; gap: 7px; color: #5b5568; font-size: 11px; font-weight: 800; letter-spacing: .06em; }.room-input { width: 100%; border: 1px solid #d5d0dc; border-radius: 10px; background: #fff; padding: 12px; color: #252337; font: inherit; }.invite-input { min-width: 0; }.room-button { white-space: nowrap; }.room-notice { margin: 18px 0 0; border-radius: 10px; background: #fff0ef; padding: 11px 13px; color: #a23842; font-size: 13px; }
.lobby-status { display: grid; gap: 16px; margin-top: 24px; }.seat-status, .players-count { margin: 0; font-size: 16px; font-weight: 750; }.invite-box { display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: 10px; }.copy-status { grid-column: 1 / -1; margin: 0; color: #716b7b; font-size: 12px; }.seat-counts { display: grid; gap: 7px; margin: 0; padding: 14px 16px; border: 1px solid #ebe7ef; border-radius: 12px; background: #faf9fc; list-style: none; color: #625c6b; font-size: 14px; }
@media (max-width: 620px) { .room-card { padding: 26px 18px; }.join-form { grid-template-columns: 1fr; }.join-form button { width: 100%; } }
</style>
