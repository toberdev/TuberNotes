/** An iPad with a page open, and the Pencil that comes in to squeeze. */
export const HeroIpad = () => (
    <svg
        className='ipad'
        role='img'
        aria-label='An iPad with a page of handwritten calculus notes open in TuberNotes'
        viewBox='-6 -8 1310 938'
    >
        <defs>
            <linearGradient id='edge' x1='0' y1='0' x2='1' y2='1'>
                <stop offset='0' stopColor='#FDFDFE' />
                <stop offset='.25' stopColor='#A9AEB4' />
                <stop offset='.5' stopColor='#ECEEF0' />
                <stop offset='.78' stopColor='#868C93' />
                <stop offset='1' stopColor='#D8DBDE' />
            </linearGradient>
            <clipPath id='glass'>
                <rect width='1210' height='834' rx='30' />
            </clipPath>
        </defs>
        <rect x='92' y='-4' width='52' height='8' rx='3' fill='#A4A9AF' />
        <rect x='156' y='-4' width='52' height='8' rx='3' fill='#A4A9AF' />
        <rect x='-4' y='92' width='8' height='58' rx='3' fill='#A4A9AF' />
        <rect width='1298' height='922' rx='72' fill='url(#edge)' />
        <rect
            x='3.5'
            y='3.5'
            width='1291'
            height='915'
            rx='69'
            fill='#1B1C1F'
        />
        <rect x='6' y='6' width='1286' height='910' rx='67' fill='#040405' />
        <circle cx='649' cy='25' r='6' fill='#101319' />
        <circle cx='649' cy='25' r='3' fill='#1D2B45' />
        <circle cx='647.6' cy='23.6' r='1' fill='#7F9CCB' />
        <g transform='translate(44 44)'>
            <g clipPath='url(#glass)'>
                <rect width='1210' height='834' fill='#F3F4F6' />
                <image
                    href='/static/shots/page.webp'
                    width='1210'
                    height='834'
                    preserveAspectRatio='xMidYMid slice'
                />
                <image
                    href='/static/shots/wheel.webp'
                    width='1210'
                    height='834'
                    preserveAspectRatio='xMidYMid slice'
                    className='wheel'
                />
            </g>
        </g>
        <defs>
            <linearGradient id='p-barrel' x1='0' x2='1'>
                <stop offset='0' stopColor='#AEB4BC' />
                <stop offset='.14' stopColor='#E4E7EA' />
                <stop offset='.36' stopColor='#FFFFFF' />
                <stop offset='.66' stopColor='#F3F4F6' />
                <stop offset='.88' stopColor='#C6CBD1' />
                <stop offset='1' stopColor='#979EA7' />
            </linearGradient>
            <filter id='p-soft' x='-60%' y='-10%' width='220%' height='120%'>
                <feGaussianBlur stdDeviation='13' />
            </filter>
        </defs>
        <g transform='translate(44 44)'>
            <g className='pencil'>
                <path
                    d='M0 6L30 90V863H-14V90Z'
                    fill='#1C2024'
                    fillOpacity='.3'
                    filter='url(#p-soft)'
                    transform='rotate(-33)'
                />
                <g transform='rotate(-40)'>
                    <path
                        d='M-23 104C-23 92 -18 74 -13 58L-3.4 9Q0 -1 3.4 9L13 58C18 74 23 92 23 104V849Q23 863 9 863H-9Q-23 863 -23 849Z'
                        fill='url(#p-barrel)'
                    />
                    <path
                        d='M-12.4 56Q0 61 12.4 56'
                        fill='none'
                        stroke='#9BA1A9'
                        strokeWidth='1.4'
                    />
                    <path
                        d='M-23 104Q0 112 23 104'
                        fill='none'
                        stroke='#C3C8CE'
                        strokeWidth='1'
                    />
                    <rect
                        className='squeeze'
                        x='-23'
                        y='150'
                        width='46'
                        height='190'
                        rx='8'
                        fill='#1D6FB8'
                        fillOpacity='0'
                    />
                    <text
                        transform='translate(5 673) rotate(90)'
                        fontSize='17'
                        fill='#A3A9B1'
                        letterSpacing='.5'
                    >
                        Pencil Pro
                    </text>
                </g>
            </g>
        </g>
    </svg>
)
