export interface AudioState {
  status: number;
  position: number;
  events: number;
  older?: number;
  newer?: number;
}

export function open(uri: string, fd: number, length: number, offsetMs: number): object;
export function configure(handle: object, effect: string, skip: boolean, speed: number, volume: number): boolean;
export function play(handle: object, audible: boolean): boolean;
export function inspect(handle: object, meter?: boolean): AudioState;
export function close(handle: object): void;
