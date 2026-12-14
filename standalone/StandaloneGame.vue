<script setup lang="ts">
import { createClient } from '@supabase/supabase-js';
import { onMounted, ref, shallowRef } from 'vue';

import CodenamesGame from '../resources/js/components/CodenamesGame.vue';
import OnlineRoom from './OnlineRoom.vue';

const url = import.meta.env.VITE_SUPABASE_URL;
const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY;
const configured = Boolean(url && key?.startsWith('sb_publishable_'));
const status = ref<'idle' | 'connecting' | 'connected' | 'error'>('idle');
let client: ReturnType<typeof createClient> | undefined;
const roomClient = shallowRef<ReturnType<typeof createClient>>();
const playerId = ref('');
const invite = new URLSearchParams(window.location.search).get('room') ?? '';
const local = ref(false);

async function connectGuest(): Promise<void> {
    if (!configured || status.value === 'connecting') {
        return;
    }

    status.value = 'connecting';

    try {
        client ??= createClient(url, key);
        const existing = await client.auth.getSession();

        if (existing.error) {
            throw existing.error;
        }

        let session = existing.data.session;

        if (!session) {
            const guest = await client.auth.signInAnonymously();

            if (guest.error || !guest.data.session) {
                throw guest.error ?? new Error('Guest session unavailable');
            }

            session = guest.data.session;
        }

        await client.realtime.setAuth();
        playerId.value = session.user.id;
        roomClient.value = client;
        status.value = 'connected';
    } catch {
        status.value = 'error';
    }
}

onMounted(() => void connectGuest());
</script>

<template>
    <CodenamesGame v-if="local" />
    <OnlineRoom
        v-else-if="roomClient"
        :client="roomClient"
        :player-id="playerId"
        :invite="invite"
        @local="local = true"
    />
    <section
        v-else
        class="grid min-h-screen place-items-center bg-stone-950 p-6 text-center text-white"
    >
        <div class="w-full max-w-xl space-y-4">
            <h1 class="text-4xl font-black">Codenames</h1>
            <button
                type="button"
                class="rounded-md border border-white/40 px-5 py-3 font-semibold hover:bg-white/10"
                @click="local = true"
            >
                Host locally
            </button>
            <p v-if="configured && status === 'connecting'" role="status" class="text-sm text-stone-400">
                Connecting to online rooms…
            </p>
            <p v-else-if="configured && status === 'error'" role="status" class="text-sm text-amber-300">
                Online rooms are unavailable. Try again or host locally.
            </p>
            <button
                v-if="configured && status === 'error'"
                type="button"
                class="rounded-md bg-white px-4 py-2 font-semibold text-stone-950"
                @click="connectGuest"
            >
                Retry online connection
            </button>
            <p v-if="!configured" class="text-sm text-stone-400">
                Online rooms are not configured for this build.
            </p>
        </div>
    </section>
</template>
