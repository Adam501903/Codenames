# Rules

Four to eight players in two teams, red and blue, of at least two. One player in each team is the **spymaster**; the others are **operatives**.

## The table

25 words lie on the table, drawn from the 372 in `src/domain/words.ts`. The server draws which team starts. 9 words belong to that team, 8 to the other one, 7 are neutral and 1 is the assassin. Only the spymasters see which is which. Once a card is open, everybody does.

## A turn

1. The spymaster gives **one word and a number** from 0 to 9: how many cards it is about. The word has up to 30 letters or digits, and may have hyphens and apostrophes. It may not be, contain or be part of a word on a card that is still closed, whatever the accents and capitals. So "ear" is refused while "Bear" is closed.
2. The operatives open cards, one at a time, and at least one. Any of them may; the first to open a card decides for the team.
3. Their own color: they may go on, up to **one card more than the number**, or end the turn. With 0 there is no limit.
4. A neutral card or one of the other team's ends the turn.

## The end

- A team whose words are all open wins, whoever opened the last one.
- A team that opens the assassin loses at once.
- A team with no people left loses.

## Time and absence

Each clue and each guess has 120 seconds (`turnTimeoutSeconds`), with 30 more for the first clue. When it runs out:

- After at least one guess, the turn just ends.
- Without a clue or a guess, one of the **other team's** words is opened, and those who were waited for are marked away. While all of those whose move it is are away, their turns are skipped after 2 seconds, until one presses Resume.

So a game that everyone walks out on still ends. Someone who leaves can't come back. A bot does their job if nobody else in the team can.

## The bots

Bots fill empty seats and play either role. They only act where no person can: a bot operative leaves the guessing to its human partners.

- As spymaster, a bot picks a word from the deck that isn't on the table, close in meaning to up to three of its team's words and further from all others. It does not repeat a clue.
- As operative, it opens the card whose word is most like the clue. It is never told the colors. For a word it doesn't know, it opens any card.

Meanings come from word data on the server (`data/`). Someone alone with bots in a development game has no time limit.
