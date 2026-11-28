'use client';
import { createContext, useContext, useEffect, useState } from 'react';
import { dictionaries, Dictionary, Locale } from '@/lib/i18n/dictionaries';

type LanguageContextType = {
  locale: Locale;
  t: Dictionary;
  setLocale: (loc: Locale) => void;
};

const LanguageContext = createContext<LanguageContextType | null>(null);

export function LanguageProvider({ children }: { children: React.ReactNode }) {
  const [locale, setLocaleState] = useState<Locale>('en');

  useEffect(() => {
    const saved = localStorage.getItem('fleetpulse_lang') as Locale;
    if (saved && (saved === 'en' || saved === 'lt')) {
      setLocaleState(saved);
    }
  }, []);

  const setLocale = (loc: Locale) => {
    setLocaleState(loc);
    localStorage.setItem('fleetpulse_lang', loc);
  };

  return (
    <LanguageContext.Provider value={{ locale, t: dictionaries[locale], setLocale }}>
      {children}
    </LanguageContext.Provider>
  );
}

export function useLanguage() {
  const ctx = useContext(LanguageContext);
  if (!ctx) throw new Error('useLanguage must be used within LanguageProvider');
  return ctx;
}
