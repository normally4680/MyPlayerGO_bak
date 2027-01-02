/** Actions that go on while their key is held down. Any other runs once for a
 * press: Space held down would pause and play in turns. */
const REPEATS = new Set(['seekBack', 'seekForward', 'seekBackFast', 'seekForwardFast', 'speedDown', 'speedUp', 'frameBack', 'frameForward', 'volumeUp', 'volumeDown']);

/** Whether a keydown is only the key being held, for an action that takes one press. */
export const heldOnly = (repeat: boolean, act: string | undefined, key: string) => repeat && (act ? !REPEATS.has(act) : key === 'MediaPlayPause');
