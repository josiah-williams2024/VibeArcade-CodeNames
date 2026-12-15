import { remainingFor } from './game';
import type { Card, GameState } from './game';

type PublicCard = Omit<Card, 'identity'> & { identity?: Card['identity'] };

export function publicBoard(state: GameState) {
    const cards = state.cards.map(({ word, revealed, identity }): PublicCard =>
        revealed ? { word, revealed, identity } : { word, revealed },
    );

    return {
        cards,
        startingTeam: state.startingTeam,
        currentTeam: state.currentTeam,
        winner: state.winner,
        cooperative: state.cooperative ?? false,
        remaining: {
            red: remainingFor(state.cards, 'red'),
            blue: remainingFor(state.cards, 'blue'),
        },
    };
}
