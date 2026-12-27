export interface SoundPreset {
  key: string;
  label: string;
  tip: string;
}

export const ORIGINAL = 'original';
export const effects: SoundPreset[] = [
  { key: 'bass', label: '超重低音', tip: '增强鼓点力度，让低音更浑厚' },
  { key: 'clear', label: '清澈人声', tip: '减轻低频浑浊感，听清咬字' },
  { key: 'level', label: '音量均衡', tip: '减小对白与配乐之间的音量差' },
  { key: 'quiet', label: '底噪抑制', tip: '减弱说话间隙的轻微杂音' },
  { key: 'sleep', label: '助眠音效', tip: '柔化高音，压低突然响起的声音' },
  { key: 'focus', label: '人声聚焦', tip: '突出居中对白，减弱两侧的伴奏' },
  { key: 'bright', label: '高频提亮', tip: '让偏闷的录音更明亮' },
  { key: 'warm', label: '深沉抒情', tip: '增添中低频的暖意，柔化齿音' },
  { key: 'wide', label: '宽广声场', tip: '拓宽立体声，单声道加入轻微回响' },
  { key: 'live', label: '现场环境', tip: '短促的反射声，像在小剧场前排' },
  { key: 'theater', label: '剧院混响', tip: '让声音在大厅里自然延展' },
  { key: 'valley', label: '山谷混响', tip: '拉长回声，营造空旷的山谷感' },
  { key: 'suspense', label: '恐怖悬疑', tip: '压暗音色，加入低沉的回声' }
];

export function effectLabel(key: string): string {
  return effects.find(v => v.key === key)?.label ?? '原声';
}

export function rateAllowed(speed: number): boolean {
  return speed >= 0.5 && speed <= 3 && Math.abs(speed * 20 - Math.round(speed * 20)) < 1e-8;
}
