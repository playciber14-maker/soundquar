import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import './index.css';
import { App } from './App';
import { DesignProvider, applyDesign } from './ui/design';
import { loadPreset } from './lib/design';
import { webStorage } from './lib/store';

applyDesign(loadPreset(webStorage()));          // before the first paint, so there is no flash of another look

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <DesignProvider>
      <App />
    </DesignProvider>
  </StrictMode>,
);

