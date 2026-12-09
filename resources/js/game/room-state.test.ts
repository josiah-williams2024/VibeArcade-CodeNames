import { expect, it } from 'vitest';

import { newGame, reveal } from './game';
import { publicBoard } from './room-state';

it('shares only revealed identities in the public room snapshot', () => {
    const game = newGame();
    const index = game.cards.findIndex(
        (card) => card.identity === game.startingTeam,
    );
    const snapshot = publicBoard(reveal(game, index));

    expect(snapshot.cards[index]).toEqual({
        word: game.cards[index].word,
        revealed: true,
        identity: game.startingTeam,
    });
    expect(snapshot.cards.filter((card) => 'identity' in card)).toHaveLength(1);
    expect(snapshot.remaining[game.startingTeam]).toBe(8);
});
