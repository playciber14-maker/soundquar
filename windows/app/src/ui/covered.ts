import { createContext, useContext } from 'react';

/** The page lies under the big "Сейчас играет" screen: nothing on it has to move or count seconds. */
export const Covered = createContext(false);
export const useCovered = () => useContext(Covered);
