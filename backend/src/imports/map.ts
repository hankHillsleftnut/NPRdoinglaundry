import { z } from 'zod';
import { DoorError } from '../doors/errors.js';
import { INTEGRATION_CATALOG } from '../services/integration-catalog.js';

export const FILE_SOURCES: ReadonlySet<string> = new Set([
  ...INTEGRATION_CATALOG.filter((p) => p.collectionMode === 'data_export').map((p) => p.id), 'youtube',
]);
const EXTENSIONS = new Set(['.zip', '.json', '.html', '.csv', '.txt']);

export function importState(status: string): 'waiting' | 'reading' | 'read' | 'failed' | 'unknown' {
  switch (status) {
    case 'awaiting_upload': return 'waiting';
    case 'uploaded': case 'queued': case 'processing': return 'reading';
    case 'completed': return 'read';
    case 'failed': return 'failed';
    default: return 'unknown';
  }
}

export function extensionOf(filename: string): string {
  const extension = filename.slice(filename.lastIndexOf('.')).toLowerCase();
  if (!EXTENSIONS.has(extension)) throw new DoorError('invalid_request');
  return extension;
}

export function storagePath(userId: string, sourceId: string, id: string, extension: string): string {
  if (!z.string().uuid().safeParse(userId).success || !z.string().uuid().safeParse(id).success || !FILE_SOURCES.has(sourceId) || !EXTENSIONS.has(extension)) throw new DoorError('invalid_request');
  return `${userId}/${sourceId}/${id}${extension}`;
}
