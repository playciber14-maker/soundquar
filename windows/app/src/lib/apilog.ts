// "Журнал запросов API": a debug option. When on, the app writes the paths and parameter NAMES of the site's own API
// calls (never values, headers, cookies or tokens) to %LOCALAPPDATA%\SoundQuar\Logs\api-paths.log. Off by default.
import type { KeyValue } from './store';

export function loadApiLog(kv: KeyValue): boolean { try { return kv.get('sq.debugApi') === '1'; } catch { return false; } }
export function saveApiLog(kv: KeyValue, on: boolean) { try { kv.set('sq.debugApi', on ? '1' : '0'); } catch { /* storage may be unavailable */ } }
