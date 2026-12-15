<script setup lang="ts">
import { computed, ref, watch } from 'vue';

import { endTurn, newGame, otherTeam, remainingFor, reveal } from '@/game/game';
import type { Card, Team } from '@/game/game';
import type { publicBoard } from '@/game/room-state';

const props = defineProps<{
    room?: {
        board: ReturnType<typeof publicBoard>;
        key: Card['identity'][];
        spymaster: boolean;
        canGuess: boolean;
        waiting?: boolean;
        spectator?: boolean;
        history?: { team: Team; word: string; number: number; turn: number }[];
    };
}>();
const emit = defineEmits<{ reveal: [index: number]; pass: [] }>();

const localGame = ref(newGame());
const game = computed(() => props.room?.board ?? localGame.value);
const localSpymasterView = ref(false);
const spymasterView = computed(
    () => props.room?.spymaster ?? localSpymasterView.value,
);
const handoff = ref(false);
const revealsThisTurn = ref(0);

const gameOver = computed(() => game.value.winner !== null);
const winnerMessage = computed(() => {
    const winner = game.value.winner;

    if (!winner) {
        return '';
    }

    if (roomCooperative.value) {
        return winner === 'red'
            ? 'You found every agent!'
            : 'You found the assassin';
    }

    return `${teamName[winner]} team wins!`;
});
const roomCooperative = computed(() => props.room?.board.cooperative ?? false);
const themeTeam = computed<Team>(
    () => game.value.winner ?? game.value.currentTeam,
);

const remaining = computed(
    () =>
        props.room?.board.remaining ?? {
            red: remainingFor(localGame.value.cards, 'red'),
            blue: remainingFor(localGame.value.cards, 'blue'),
        },
);

const teamName: Record<Team, string> = { red: 'Red', blue: 'Blue' };

const tones: Record<
    Team,
    { page: string; bar: string; ring: string; text: string }
> = {
    red: {
        page: 'bg-red-50',
        bar: 'bg-red-600',
        ring: 'ring-red-300',
        text: 'text-red-600',
    },
    blue: {
        page: 'bg-blue-50',
        bar: 'bg-blue-600',
        ring: 'ring-blue-300',
        text: 'text-blue-600',
    },
};

const identityClasses: Record<Card['identity'], string> = {
    red: 'bg-red-600 text-white border-red-700',
    blue: 'bg-blue-600 text-white border-blue-700',
    neutral: 'bg-amber-100 text-stone-700 border-amber-200',
    assassin: 'bg-stone-900 text-white border-black',
};

watch(
    () => game.value.currentTeam,
    () => {
        if (!props.room && !gameOver.value) {
            handoff.value = true;
        }
    },
);

function canReveal(card: (typeof game.value.cards)[number]): boolean {
    return (
        !card.revealed &&
        !gameOver.value &&
        !spymasterView.value &&
        !handoff.value &&
        (props.room?.canGuess ?? true)
    );
}

function onReveal(index: number): void {
    if (!canReveal(game.value.cards[index])) {
        return;
    }

    if (props.room) {
        emit('reveal', index);

        return;
    }

    const before = localGame.value;

    localGame.value = reveal(before, index);
    revealsThisTurn.value =
        game.value.currentTeam === before.currentTeam
            ? revealsThisTurn.value + 1
            : 0;
}

function onEndTurn(): void {
    if (props.room) {
        emit('pass');

        return;
    }

    localGame.value = endTurn(localGame.value);
    revealsThisTurn.value = 0;
}

function onStartTurn(): void {
    handoff.value = false;
}

function onNewGame(): void {
    localGame.value = newGame();
    localSpymasterView.value = false;
    handoff.value = false;
    revealsThisTurn.value = 0;
}

function cardClasses(
    card: (typeof game.value.cards)[number],
    index: number,
): string {
    const identity = card.identity ?? props.room?.key[index];

    if (identity && (card.revealed || spymasterView.value)) {
        return `${identityClasses[identity]} ${card.revealed && spymasterView.value ? 'opacity-30' : ''}`;
    }

    return canReveal(card) ? 'bg-white hover:bg-stone-50' : 'bg-white';
}

const CONFETTI_COUNT = 80;
const confettiColours = [
    '#facc15',
    '#fb923c',
    '#f472b6',
    '#a78bfa',
    '#4ade80',
    '#ffffff',
];

const confetti = computed(() => {
    if (!gameOver.value) {
        return [];
    }

    return Array.from({ length: CONFETTI_COUNT }, (_, i) => ({
        id: i,
        style: {
            left: `${(i / CONFETTI_COUNT) * 100}%`,
            backgroundColor: confettiColours[i % confettiColours.length],
            animationDelay: `${((i * 37) % 100) / 50}s`,
            animationDuration: `${2.5 + ((i * 13) % 10) / 5}s`,
        },
    }));
});
</script>

<template>
    <div
        class="min-h-screen text-stone-900 transition-colors duration-500"
        :class="tones[themeTeam].page"
    >
        <div
            class="px-8 py-5 text-white transition-colors duration-500"
            :class="tones[themeTeam].bar"
        >
            <div class="mx-auto flex max-w-4xl items-center justify-between">
                <div>
                    <p
                        class="text-3xl font-bold tracking-tight"
                        data-testid="current-team"
                    >
                        <template v-if="room?.waiting"
                            >Waiting to start</template
                        >
                        <template v-else-if="game.winner">{{
                            winnerMessage
                        }}</template>
                        <template v-else-if="roomCooperative"
                            >Two-player co-op</template
                        >
                        <template v-else
                            >{{ teamName[game.currentTeam] }} team's
                            turn</template
                        >
                    </p>
                    <div v-if="room" class="mt-1 text-sm">
                        <slot name="room-status" />
                    </div>
                    <p v-else class="mt-1 text-sm opacity-90">
                        <template v-if="game.winner"
                            >Press New Game to play again.</template
                        >
                        <template v-else-if="revealsThisTurn === 0"
                            >Spymaster gives a clue, then operatives tap
                            cards.</template
                        >
                        <template v-else
                            >{{ revealsThisTurn }} revealed this turn — keep
                            going or pass.</template
                        >
                    </p>
                </div>
                <div class="flex items-center gap-3">
                    <label v-if="!room" class="flex items-center gap-2 text-sm">
                        <input v-model="localSpymasterView" type="checkbox" />
                        Spymaster View
                    </label>
                    <button
                        v-if="!room?.waiting && !room?.spectator"
                        type="button"
                        class="rounded-md bg-white/20 px-4 py-2 font-semibold hover:bg-white/30 disabled:cursor-not-allowed disabled:opacity-40"
                        :disabled="
                            gameOver || handoff || (room && !room.canGuess)
                        "
                        @click="onEndTurn"
                    >
                        {{
                            roomCooperative
                                ? 'End guessing'
                                : `Pass to ${teamName[otherTeam(game.currentTeam)]} →`
                        }}
                    </button>
                    <button
                        v-if="!room"
                        type="button"
                        class="rounded-md bg-white px-4 py-2 font-semibold text-stone-900 hover:bg-stone-100"
                        @click="onNewGame"
                    >
                        New Game
                    </button>
                </div>
            </div>
        </div>

        <div
            class="mx-auto flex max-w-4xl items-center justify-center gap-10 py-4 text-xl font-semibold"
        >
            <span
                class="text-red-600"
                :class="{ 'opacity-40': themeTeam !== 'red' }"
                >{{ roomCooperative ? 'Agents' : 'Red' }} ·
                {{ remaining.red }} left</span
            >
            <span
                v-if="!roomCooperative"
                class="text-blue-600"
                :class="{ 'opacity-40': themeTeam !== 'blue' }"
                >Blue · {{ remaining.blue }} left</span
            >
        </div>

        <div
            class="mx-auto grid max-w-7xl gap-4 px-4"
            :class="{
                'xl:grid-cols-[minmax(0,1fr)_minmax(0,56rem)_minmax(0,1fr)]':
                    room,
            }"
        >
            <aside
                v-if="room && !room.waiting"
                class="order-2 self-start rounded-lg bg-white/80 p-3 text-red-800 xl:order-0"
            >
                <h2 class="font-bold">
                    {{ roomCooperative ? 'Clue history' : 'Red clues' }}
                </h2>
                <ol class="break-words">
                    <li
                        v-for="clue in room.history?.filter(
                            (entry) => entry.team === 'red',
                        )"
                        :key="clue.turn"
                    >
                        {{ clue.word }} · {{ clue.number }}
                    </li>
                </ol>
            </aside>
            <div
                class="relative mx-auto w-full max-w-4xl rounded-xl p-3 ring-4 transition-all duration-500"
                :class="[tones[themeTeam].ring, { 'xl:col-start-2': room }]"
            >
                <div
                    class="grid grid-cols-5 gap-3 transition-all duration-300"
                    :class="{ 'blur-sm': handoff }"
                >
                    <button
                        v-for="(card, index) in game.cards"
                        :key="card.word"
                        type="button"
                        class="flex h-24 min-w-0 items-center justify-center rounded-lg border border-stone-300 text-xs font-medium break-all uppercase shadow-sm transition-colors sm:text-lg"
                        :class="[
                            cardClasses(card, index),
                            canReveal(card)
                                ? 'cursor-pointer'
                                : 'cursor-default',
                            room?.canGuess && canReveal(card)
                                ? 'border-stone-500 hover:border-stone-900 hover:ring-2 hover:ring-stone-900 focus-visible:ring-2 focus-visible:ring-stone-900'
                                : '',
                        ]"
                        :disabled="!canReveal(card)"
                        @click="onReveal(index)"
                    >
                        {{ card.word }}
                    </button>
                </div>

                <Transition
                    enter-active-class="transition duration-300"
                    enter-from-class="translate-y-4 opacity-0"
                >
                    <div
                        v-if="handoff"
                        class="absolute inset-0 flex items-center justify-center"
                    >
                        <div
                            class="flex flex-col items-center gap-4 rounded-2xl bg-white p-10 text-center shadow-2xl"
                        >
                            <p
                                class="text-sm font-bold tracking-widest text-stone-500 uppercase"
                            >
                                Turn over
                            </p>
                            <p
                                class="text-3xl font-black"
                                :class="tones[game.currentTeam].text"
                            >
                                Pass the screen to
                                {{ teamName[game.currentTeam] }} team
                            </p>
                            <button
                                type="button"
                                class="rounded-lg px-8 py-3 text-lg font-semibold text-white"
                                :class="tones[game.currentTeam].bar"
                                @click="onStartTurn"
                            >
                                Start {{ teamName[game.currentTeam] }}'s turn
                            </button>
                        </div>
                    </div>
                </Transition>

                <div
                    v-if="game.winner"
                    class="absolute inset-0 flex items-center justify-center bg-white/50"
                >
                    <p
                        class="rounded-2xl px-12 py-6 text-5xl font-black text-white shadow-2xl"
                        :class="tones[game.winner].bar"
                        data-testid="winner"
                    >
                        {{ winnerMessage }}
                    </p>
                </div>
            </div>

            <aside
                v-if="room && !room.waiting && !roomCooperative"
                class="order-3 self-start rounded-lg bg-white/80 p-3 text-blue-800 xl:order-0"
            >
                <h2 class="font-bold">Blue clues</h2>
                <ol class="break-words">
                    <li
                        v-for="clue in room.history?.filter(
                            (entry) => entry.team === 'blue',
                        )"
                        :key="clue.turn"
                    >
                        {{ clue.word }} · {{ clue.number }}
                    </li>
                </ol>
            </aside>
        </div>
        <div
            v-if="game.winner && (!roomCooperative || game.winner === 'red')"
            class="pointer-events-none fixed inset-0 overflow-hidden"
            aria-hidden="true"
        >
            <span
                v-for="piece in confetti"
                :key="piece.id"
                class="confetti absolute -top-4 h-3 w-2 rounded-sm"
                :style="piece.style"
            />
        </div>
    </div>
</template>

<style scoped>
.confetti {
    animation-name: confetti-fall;
    animation-timing-function: linear;
    animation-iteration-count: infinite;
}

@keyframes confetti-fall {
    0% {
        transform: translateY(0) rotate(0deg);
        opacity: 1;
    }

    100% {
        transform: translateY(110vh) rotate(720deg);
        opacity: 0.6;
    }
}
</style>
