<script setup lang="ts">
import { createClient } from '@supabase/supabase-js';
import { ref } from 'vue';

import CodenamesGame from '../resources/js/components/CodenamesGame.vue';

const url = import.meta.env.VITE_SUPABASE_URL;
const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY;
const configured = Boolean(url && key?.startsWith('sb_publishable_'));
const status = ref<'idle' | 'connecting' | 'connected' | 'error'>('idle');
let client: ReturnType<typeof createClient> | undefined;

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

        if (!existing.data.session) {
            const guest = await client.auth.signInAnonymously();

            if (guest.error || !guest.data.session) {
                throw guest.error ?? new Error('Guest session unavailable');
            }
        }

        status.value = 'connected';
    } catch {
        status.value = 'error';
    }
}
</script>

<template>
    <section
        v-if="configured"
        aria-label="Online play setup"
        class="flex flex-wrap items-center justify-center gap-3 bg-stone-950 px-5 py-3 text-sm text-white"
    >
        <button
            v-if="status !== 'connected'"
            type="button"
            class="rounded-md border border-white/40 px-3 py-1.5 font-medium hover:bg-white/10 disabled:opacity-60"
            :disabled="status === 'connecting'"
            @click="connectGuest"
        >
            {{ status === 'connecting' ? 'Connecting…' : 'Connect as guest' }}
        </button>
        <p role="status">
            <template v-if="status === 'connected'">
                Guest session ready. Online rooms are still in development.
            </template>
            <template v-else-if="status === 'error'">
                Could not connect as a guest. Try again.
            </template>
        </p>
    </section>
    <CodenamesGame />
</template>
