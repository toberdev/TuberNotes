import { type ClassValue, clsx } from 'clsx'
import { extendTailwindMerge } from 'tailwind-merge'

const merge = extendTailwindMerge({
    extend: {
        theme: {
            radius: ['tray', 'card', 'control', 'pane'],
            shadow: ['card', 'rest', 'tray', 'pane', 'dialog', 'focus', 'bad'],
        },
    },
})

export const cn = (...classes: ClassValue[]) => merge(clsx(classes))
