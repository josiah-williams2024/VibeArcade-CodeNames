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
        class="landing"
    >
        <div class="landing-card">
            <div class="landing-art" aria-hidden="true"><i class="red"/><i class="blue"/><i/><i class="blue"/><i class="red"/><i/><i class="black"/><i class="blue"/><i/></div>
            <p class="eyebrow">VIBE ARCADE / WORD GAME</p>
            <h1>Codenames</h1>
            <p class="landing-copy">Give clever clues, find your team’s agents, and keep clear of the assassin.</p>
            <div class="landing-options">
                <button type="button" class="landing-option primary" @click="local = true"><span>◫</span><strong>Host locally</strong><small>Share one screen and pass the turns</small></button>
                <button type="button" class="landing-option" :disabled="status === 'connecting'" @click="roomClient ? undefined : connectGuest()"><span>◎</span><strong>{{ status === 'connecting' ? 'Connecting…' : 'Play online' }}</strong><small>Create a room or join with an invite</small></button>
            </div>
            <p v-if="configured && status === 'error'" role="status" class="setup-note">Online rooms are unavailable. Try again or host locally.</p>
            <button
                v-if="configured && status === 'error'"
                type="button"
                class="retry"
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

<style scoped>
.landing { min-height: 100vh; display: grid; place-items: center; padding: 24px; background: radial-gradient(circle at 50% 10%, #303a61, #111523 55%, #090b12); color: #f8fafc; }
.landing-card { width: min(620px, 100%); padding: 38px; border: 1px solid rgb(255 255 255 / 12%); border-radius: 28px; background: rgb(20 25 42 / 88%); box-shadow: 0 30px 90px rgb(0 0 0 / 35%); text-align: center; }
.landing-art { display: grid; width: 180px; margin: 0 auto 26px; padding: 13px; grid-template-columns: repeat(3, 1fr); gap: 8px; border: 1px solid rgb(255 255 255 / 18%); border-radius: 18px; background: #33436d; transform: rotate(-4deg); box-shadow: 0 10px 0 #1d294d; }
.landing-art i { aspect-ratio: 1; border-radius: 5px; background: #f5e7c8; box-shadow: inset 0 2px 4px rgb(0 0 0 / 25%); }.landing-art .red { background: #dd5864; }.landing-art .blue { background: #5794e8; }.landing-art .black { background: #121728; }
.eyebrow { margin: 0; color: #9eb8ff; font-size: 10px; font-weight: 800; letter-spacing: .2em; }.landing-card h1 { margin: 9px 0; font-size: clamp(42px, 8vw, 72px); line-height: .95; letter-spacing: -.06em; }.landing-copy { max-width: 440px; margin: 0 auto; color: #aeb8cf; font-size: 16px; line-height: 1.6; }
.landing-options { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; margin-top: 28px; }.landing-option { display: grid; gap: 5px; min-height: 145px; padding: 19px 15px; border: 1px solid rgb(255 255 255 / 16%); border-radius: 16px; background: rgb(255 255 255 / 6%); color: #f8fafc; text-align: left; cursor: pointer; }.landing-option:hover:not(:disabled) { background: rgb(255 255 255 / 12%); }.landing-option.primary { border-color: #6e8fe9; background: #526ba7; }.landing-option span { font-size: 24px; }.landing-option strong { font-size: 17px; }.landing-option small { color: #b9c3d8; line-height: 1.35; }.landing-option.primary small { color: #e5ebff; }.landing-option:disabled { cursor: wait; opacity: .65; }.setup-note { margin: 18px 0 0; color: #f3c988; font-size: 13px; }.retry { margin-top: 14px; padding: 9px 14px; border: 0; border-radius: 9px; background: #f8fafc; color: #182036; font-weight: 800; cursor: pointer; }
@media (max-width: 520px) { .landing-card { padding: 26px 18px; }.landing-options { grid-template-columns: 1fr; }.landing-option { min-height: auto; } }
</style>
