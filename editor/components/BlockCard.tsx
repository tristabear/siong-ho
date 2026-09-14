"use client";

import type { Block } from "@/lib/tokens";
import type { ResolvedTiming } from "@/lib/timing";
import { formatClock } from "@/lib/timing";
import LineRow from "./LineRow";

type Props = {
  block: Block;
  index: number;
  timing: ResolvedTiming;
  /** A long run of this block's characters came back from alignment at
   *  an implausibly short duration each - a known cost of aligning in
   *  bounded-length chunks rather than over the whole recording (see
   *  editor/lib/timing.ts's findSuspiciousBlocks()). Worth a manual
   *  listen; not necessarily wrong. */
  maybeMisaligned?: boolean;
  maxChars: number;
  canMergeUp: boolean;
  /** Absent when there is no audio for this session. */
  onPlay?: (blockId: string, start: number, end: number) => void;
  isPlaying?: boolean;
  registerRef: (lineId: string, el: HTMLTextAreaElement | null) => void;
  onChangeText: (lineId: string, nextText: string) => void;
  onSplit: (lineId: string, tokenIndex: number) => void;
  onMergeBackwards: (lineId: string) => void;
  onPasteMultiline: (lineId: string, text: string) => void;
  onBreakAtLine: (blockIndex: number, lineIndex: number) => void;
  onMergeUp: (blockIndex: number) => void;
  onDelete: (blockIndex: number) => void;
};

export default function BlockCard({
  block,
  index,
  timing,
  maybeMisaligned,
  maxChars,
  canMergeUp,
  onPlay,
  isPlaying,
  registerRef,
  onChangeText,
  onSplit,
  onMergeBackwards,
  onPasteMultiline,
  onBreakAtLine,
  onMergeUp,
  onDelete,
}: Props) {
  return (
    <section className="block">
      <header className="block-head">
        <span className="block-index">{String(index + 1).padStart(2, "0")}</span>
        {onPlay ? (
          <button
            type="button"
            className="play"
            data-playing={isPlaying}
            onClick={() => onPlay(block.id, timing.start, timing.end)}
            title={`播放這段（${formatClock(timing.start)} – ${formatClock(timing.end)}）`}
            aria-label={isPlaying ? "停止播放" : "播放這段字幕"}
          >
            <span className="play-icon" aria-hidden="true" />
            <span className="block-time">{formatClock(timing.start)}</span>
          </button>
        ) : (
          <span className="block-time">
            {formatClock(timing.start)} &ndash; {formatClock(timing.end)}
          </span>
        )}
        {timing.derived && (
          <span className="badge" title="這段字幕沒有原始時間軸，時間是沿用前後字幕推估的">
            推估
          </span>
        )}
        <span style={{ flex: 1 }} />
        <span className="block-tools">
          {canMergeUp && (
            <button
              type="button"
              className="btn btn-quiet"
              onClick={() => onMergeUp(index)}
              title="把這段字幕併入上一段"
            >
              併入上段
            </button>
          )}
          <button
            type="button"
            className="btn btn-quiet"
            onClick={() => onDelete(index)}
            title="刪除這段字幕"
          >
            刪除
          </button>
        </span>
      </header>

      {maybeMisaligned && (
        <p className="block-flag" title="這段字幕對齊時，有一長段音訊被壓縮到很短的時間內，時間可能不準 - 建議對照影片聽一下">
          這裡聽不清楚，可能時間會跑掉 /ᐠ._. ྀིマ
        </p>
      )}

      {block.lines.map((line, lineIndex) => (
        <div key={line.id}>
          {lineIndex > 0 && (
            <div className="line-divider">
              <button
                type="button"
                onClick={() => onBreakAtLine(index, lineIndex)}
                title="把這個換行改成分段，讓下面成為新的一段字幕"
              >
                <span aria-hidden="true">⤶</span> 分成兩段
              </button>
            </div>
          )}
          <LineRow
            line={line}
            maxChars={maxChars}
            registerRef={registerRef}
            onChangeText={onChangeText}
            onSplit={onSplit}
            onMergeBackwards={onMergeBackwards}
            onPasteMultiline={onPasteMultiline}
          />
        </div>
      ))}
    </section>
  );
}
