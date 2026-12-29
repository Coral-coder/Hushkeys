import Foundation

/// Curated emoji recommendations for common English words, slang, reactions, and multi-word phrases.
/// Used by both the suggestion bar and the emoji picker's search bar.
enum EmojiWords {
    /// Up to three curated emoji for a single `word` (as typed, then stemmed).
    static func emoji(for word: String) -> [String] {
        let key = normalize(word)
        guard !key.isEmpty, key.count <= 28 else { return [] }
        if let hit = wordTable[key] { return hit }
        for stem in stems(of: key) {
            if let hit = wordTable[stem] { return hit }
        }
        return []
    }

    /// Up to three curated emoji matching the trailing 3-word or 2-word phrase in `words`.
    static func emoji(forPhrase words: [String]) -> [String] {
        let clean = words.map(normalize).filter { !$0.isEmpty }
        guard clean.count >= 2 else { return [] }
        if clean.count >= 3 {
            let tri = clean.suffix(3).joined(separator: " ")
            if let hit = phraseTable[tri] { return hit }
        }
        let bi = clean.suffix(2).joined(separator: " ")
        if let hit = phraseTable[bi] { return hit }
        // Try stemming the last word of a 2-word phrase ("good mornings" -> "good morning", "red flags" -> "red flag").
        let head = clean[clean.count - 2]
        for tail in stems(of: clean[clean.count - 1]) {
            if let hit = phraseTable[head + " " + tail] { return hit }
        }
        return []
    }

    /// Curated emoji matching a search query (exact phrase/word matches first, then keyword prefix matches).
    /// Powers slang, synonym, and everyday-word search in the emoji panel ("coffee", "lol", "omw", "boba").
    static func search(_ query: String, limit: Int = 40) -> [String] {
        let rawWords = query.lowercased().split(whereSeparator: { $0.isWhitespace })
            .map { normalize(String($0)) }.filter { !$0.isEmpty }
        guard !rawWords.isEmpty else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        func add(_ list: [String]) {
            for e in list where seen.insert(e).inserted {
                out.append(e)
                if out.count >= limit { return }
            }
        }
        if rawWords.count >= 2 {
            let joined = rawWords.joined(separator: " ")
            if let exact = phraseTable[joined] { add(exact) }
            add(emoji(forPhrase: rawWords))
            for (phrase, list) in phraseTable where phrase.hasPrefix(joined) || rawWords.allSatisfy({ phrase.contains($0) }) {
                add(list)
                if out.count >= limit { return out }
            }
        }
        if rawWords.count == 1, let q = rawWords.first {
            add(emoji(for: q))
            if q.count >= 2 && out.count < limit {
                for key in sortedWordKeys where key.hasPrefix(q) && key != q {
                    if let list = wordTable[key] { add(list) }
                    if out.count >= limit { return out }
                }
                for (phrase, list) in phraseTable where phrase.hasPrefix(q + " ") {
                    add(list)
                    if out.count >= limit { return out }
                }
            }
        } else if out.count < limit {
            for w in rawWords {
                add(emoji(for: w))
                if out.count >= limit { return out }
            }
        }
        return out
    }

    static func normalize(_ word: String) -> String {
        word.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
    }

    /// Simple guesses at the base word: dogs -> dog, parties -> party, boxes -> box, running -> run,
    /// baking -> bake, danced -> dance, happier -> happy, happiest -> happy.
    static func stems(of word: String) -> [String] {
        var out: [String] = []
        func add(_ s: String) { if s.count >= 2, s != word, !out.contains(s) { out.append(s) } }
        if word.hasSuffix("'s") { add(String(word.dropLast(2))) }
        if word.hasSuffix("ies"), word.count > 4 { add(String(word.dropLast(3)) + "y") }
        if word.hasSuffix("ves"), word.count > 4 {
            add(String(word.dropLast(3)) + "f")
            add(String(word.dropLast(3)) + "fe")
        }
        if word.hasSuffix("es"), word.count > 3 { add(String(word.dropLast(2))) }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 2 { add(String(word.dropLast())) }
        for suffix in ["ing", "ed", "er", "est"] where word.hasSuffix(suffix) && word.count > suffix.count + 2 {
            let base = String(word.dropLast(suffix.count))
            add(base)
            add(base + "e")
            if base.hasSuffix("i") { add(String(base.dropLast()) + "y") }
            // Doubled last letter: running -> run, stopped -> stop, bigger -> big.
            if base.count >= 3, let last = base.last, base.dropLast().last == last {
                add(String(base.dropLast()))
            }
        }
        if word.hasSuffix("ied"), word.count > 4 { add(String(word.dropLast(3)) + "y") }
        if word.hasSuffix("ly"), word.count > 4 {
            let base = String(word.dropLast(2))
            add(base)
            if base.hasSuffix("i") { add(String(base.dropLast()) + "y") }
        }
        return out
    }

    private static let wordTable: [String: [String]] = {
        var result: [String: [String]] = [:]
        for line in wordData.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2 else { continue }
            let emoji = parts.dropFirst().prefix(3).map(String.init)
            for word in parts[0].split(separator: ",") {
                let k = String(word)
                if result[k] == nil { result[k] = emoji }
            }
        }
        return result
    }()

    private static let sortedWordKeys: [String] = wordTable.keys.sorted()

    private static let phraseTable: [String: [String]] = {
        var result: [String: [String]] = [:]
        for line in phraseData.split(separator: "\n") {
            let halves = line.split(separator: "=", maxSplits: 1)
            guard halves.count == 2 else { continue }
            let emoji = halves[1].split(separator: " ", omittingEmptySubsequences: true).prefix(3).map(String.init)
            guard !emoji.isEmpty else { continue }
            for phrase in halves[0].split(separator: ",") {
                let k = phrase.trimmingCharacters(in: .whitespaces).lowercased()
                if !k.isEmpty, result[k] == nil { result[k] = emoji }
            }
        }
        return result
    }()

    /// Multi-word phrases: comma-separated phrases `=` space-separated emoji (up to 3).
    private static let phraseData = """
        good morning,mornin everyone = 🌅 ☀️ 😊
        good night,night night,sweet dreams = 🌙 😴 ✨
        happy birthday,happy bday = 🎂 🥳 🎉
        merry christmas,merry xmas = 🎄 🎅 🎁
        happy halloween = 🎃 👻 🍬
        happy thanksgiving = 🦃 🍂 🥧
        happy new year,new year,new years = 🎆 🥳 🥂
        happy easter = 🐣 🐰 🌸
        happy valentines,valentines day = 💘 🌹 ❤️
        thank you,thanks so much,tysm = 🙏 😊 🫶
        you're welcome,your welcome,no problem,no worries = 😊 👍 🫶
        love you,i love you,love u,ily = ❤️ 🥰 😘
        miss you,i miss you,miss u = 🥺 💕 🫂
        on my way,on the way = 🏃 🚗 💨
        high five = 🙌 👏
        fingers crossed,crossed fingers = 🤞 🍀
        thumbs up = 👍
        thumbs down = 👎
        red flag,red flags = 🚩 🚩
        green flag,green flags = 🟢 ✅
        side eye = 👀 😒
        best friend,best friends = 👯 🫶 💖
        work out,working out = 💪 🏋️ 🏃
        date night = 🥂 ❤️ 🕯️
        road trip = 🚗 🗺️ 🛣️
        movie night = 🍿 🎬 🛋️
        game night = 🎮 🎲 🍕
        good luck = 🍀 🤞 ✨
        my bad,so sorry = 😅 🙏
        see you,see ya,talk soon,catch you later = 👋 😊
        take care = 🫶 🤗 ❤️
        get well,feel better = 💐 🫂 ❤️‍🩹
        holy cow,oh my god,no way = 🤯 😱 😮
        oh no,uh oh = 😬 😱 🤦
        hell yeah,let's go,lets go,lfgo = 🔥 🙌 🎉
        for real = 💯 🤨
        no cap = 💯 🧢
        mind blown = 🤯 💥
        big hug,sending hugs,virtual hug = 🫂 🤗 ❤️
        in love = 😍 🥰 💘
        broken heart,heart broken = 💔 😭
        rolling eyes,eye roll = 🙄 😒
        face palm = 🤦
        mic drop = 🎤 ⬇️ 🔥
        peace out = ✌️ 👋
        chef's kiss,chefs kiss = 🤌 😘 👌
        heart hands = 🫶 ❤️
        pinky promise = 🤙 🤞
        touch grass = 🌱 🌿 😂
        burnt out,burn out,dead tired,so tired = 🫩 😮‍💨 😴
        need coffee,iced coffee,coffee break = ☕ 🧊 🫩
        bubble tea,milk tea = 🧋
        ice cream = 🍦 🍨 🍧
        hot dog = 🌭
        french fries = 🍟
        fried chicken = 🍗 🐔
        peanut butter = 🥜 🥪
        apple pie = 🥧 🍎
        birthday cake = 🎂 🎉
        alarm clock = ⏰
        credit card = 💳
        shooting star = 🌠 ✨
        full moon = 🌕 🌙
        christmas tree = 🎄 ✨
        video game,video games = 🎮 🕹️
        roller coaster = 🎢 😱
        polar bear = 🐻‍❄️ ❄️
        black cat = 🐈‍⬛ 🐾
        shake head,shaking head = 🙂‍↔️ 🙅
        nod head,nodding head = 🙂‍↕️ 👍
        so proud = 🥹 👏 🫶
        so good,so yummy = 😋 🤤 🔥
        so cute = 🥰 🥹 💖
        so funny = 😂 🤣 💀
        hang out,hanging out = 🛋️ ☕ 🎉
        stay safe = 🛡️ 🫶 ❤️
        pink heart = 🩷
        blue heart = 💙 🩵
        purple heart = 💜
        green heart = 💚
        yellow heart = 💛
        orange heart = 🧡
        black heart = 🖤
        white heart = 🤍
        brown heart = 🤎
        grey heart,gray heart = 🩶
        """

    /// One line per entry: comma-separated words, then 1 to 3 space-separated emoji.
    private static let wordData = """
        lol 😂 🤣 💀
        lmao,lmfao 🤣 😂 💀
        rofl 🤣 😂
        haha,hahaha,hahahaha,hehe 😄 😂 🤣
        laugh,funny,hilarious,comedy 😂 🤣 😆
        joke,joking,kidding,jk 😜 😂 🤡
        smile,smiling,grin 😊 😁 🙂
        happy,glad,joy,joyful,cheerful,delighted 😊 😄 🥳
        excited,hyped,stoked,pumped 🤩 🎉 🔥
        sad,unhappy,upset,down,gloomy 😢 😞 🥺
        cry,crying,tears,sob,sobbing,bawling 😭 😢 🥹
        angry,mad,furious,rage,livid,pissed 😠 😡 🤬
        annoyed,ugh,irritated,frustrated 😒 🙄 😤
        scared,afraid,fear,scary,terrified,creepy 😱 😨 👻
        nervous,anxious,stressed,panic,panicking 😬 😰 😵‍💫
        worried,worry,concerned 😟 😕 😰
        shocked,shock,omg,omfg,wow,whoa,woah 😮 😱 🤯
        shook,shaken 🫨 😱 😳
        surprise,surprised,plot 😲 🎉 😮
        confused,huh,wtf,wth,puzzled 😕 🤔 😵‍💫
        think,thinking,hmm,hmmm,wonder,curious 🤔 💭 🧠
        idea,smart,genius,clever,brilliant 💡 🧠 ✨
        brain,mind 🧠 💭
        love,loves,loving,luv,ily ❤️ 🥰 😍
        heart,hearts ❤️ 🩷 💕
        crush,adore,infatuated 😍 💘 🥰
        kiss,kisses,xoxo,mwah,smooch 😘 💋 🥰
        hug,hugs,cuddle,snuggle,embrace 🤗 🫂 ❤️
        miss,missing,longing 🥺 💔 💕
        heartbroken,breakup,heartbreak 💔 😭 ❤️‍🩹
        cute,adorable,precious,wholesome 🥰 🥹 💖
        beautiful,pretty,gorgeous,stunning,lovely 😍 ✨ 🌸
        hot,sexy,spicy,steamy 🔥 🥵 🌶️
        cool,awesome,rad,dope,sick 😎 🆒 🔥
        chill,chilling,relax,relaxed,relaxing,cozy,comfy 😌 🛋️ ☕
        nice,great,good,solid,neat 👍 😊 ✨
        ok,okay,k,kk,alright,aight 👌 👍
        yes,yeah,yep,yup,sure,yess,ya,yea 👍 ✅ 🙂‍↕️
        agree,agreed,nod,nodding,facts 🙂‍↕️ 👍 💯
        no,nope,nah,naw,disagree 👎 ❌ 🙂‍↔️
        maybe,idk,dunno,unsure 🤷 🤔
        thanks,thank,thx,ty,tysm,grateful,appreciate,appreciated 🙏 😊 🫶
        please,pls,plz,begging 🙏 🥺
        sorry,oops,whoops,apologize,apologies 😅 🙏 😬
        pray,praying,blessed,amen,hope,hoping 🙏 ✨ 🤞
        clap,bravo,applause,encore 👏 🙌 🎉
        congrats,congratulations,yay,woohoo,wahoo,hooray 🎉 👏 🥳
        party,celebrate,celebration,fiesta 🎉 🥳 🪩
        birthday,bday 🎂 🎉 🥳
        cake,cupcake 🎂 🍰 🧁
        gift,present,presents 🎁 🎀
        balloon,balloons 🎈 🎉
        wedding,married,marry,engaged,engagement,bride,groom 💍 💒 🥂
        ring,proposal 💍 💎
        baby,babies,newborn,pregnant 👶 🍼 🤰
        family 👨‍👩‍👧 🏠 ❤️
        friend,friends,bestie,bff,buddy,pal,homie 👯 🫶 🤝
        mom,mother,mama,mommy 👩 ❤️ 💐
        dad,father,papa,daddy 👨 ❤️
        kid,kids,child,children,toddler 🧒 👶
        fire,lit,flame,blazing 🔥 💥
        hundred,100,perfect,exactly,perfection 💯 ✨ 👌
        muscle,strong,gym,workout,flex,lifting,gains 💪 🏋️ 🔥
        run,running,jog,jogging,sprint,marathon 🏃 💨 👟
        walk,walking,stroll 🚶 👟
        dance,dancing,boogie,disco 💃 🕺 🪩
        swim,swimming,pool 🏊 🌊 🛟
        bike,cycling,bicycle 🚲 🚴
        yoga,meditate,meditating,zen 🧘 🪷 😌
        eyes,look,see,watching,stare,peek,peeking 👀 🫣
        ear,listen,hear,listening 👂 🎧
        nose,smell,sniff 👃 🌸
        tongue,lick 👅 😛
        point,pointing 👉 👇 👆
        wave,hi,hello,hey,heyy,hiya,howdy,bye,goodbye,cya,later 👋 😊
        omw,otw,coming,heading 🏃 🚗 💨
        brb,afk,sec ⏳ 👋
        fyi,psa,announce,announcement 📢 ℹ️
        salute,respect,aye,roger 🫡 ✊
        melt,melting,overheated,embarrassed 🫠 😳 🥵
        ghost,ghosted,boo,haunted 👻 🎃
        skull,dead,dying,ded 💀 ☠️ 😂
        poop,crap,shit 💩
        clown,clowning,circus 🤡 🎪
        alien,ufo,extraterrestrial 👽 🛸
        robot,ai,bot,android 🤖 🧠 💻
        devil,evil,naughty,mischief 😈 👿 🔥
        angel,innocent,halo,saint 😇 ✨
        sleep,sleeping,asleep,sleepy,snooze,drowsy 😴 💤 🌙
        tired,exhausted,burnout,drained,groggy,beat 🫩 😩 😴
        bed,nap,napping,pillow 🛏️ 😴 💤
        sick,ill,flu,fever,cough,sniffles,allergies 🤒 🤧 🤢
        headache,migraine,dizzy 🤕 😵‍💫 💊
        hurt,pain,ouch,ow,bruised,injured 🤕 🩹 ❤️‍🩹
        doctor,nurse,clinic,checkup 🩺 🏥 👩‍⚕️
        dentist,tooth,teeth 🦷 😁
        therapy,therapist,mental 🧠 🛋️ 🫶
        hospital,emergency,er 🏥 🚑
        medicine,meds,pill,pills,vitamins 💊 🩺
        vomit,puke,gross,ew,eww,yuck,disgusting 🤮 🤢
        cold,freezing,chilly,shivering 🥶 ❄️ 🧣
        sweat,sweaty,humid 😅 💦 🥵
        star,stars,starry ⭐ 🌟 ✨
        sparkle,sparkles,magic,magical,glitter,shiny ✨ 🪄 🌟
        moon,night,midnight,lunar 🌙 🌕 🌃
        sun,sunny,sunshine,daylight ☀️ 🌞 🕶️
        rain,rainy,raining,drizzle,downpour 🌧️ ☔ 💧
        snow,snowing,snowy,blizzard,frost ❄️ ☃️ 🌨️
        storm,thunder,thunderstorm ⛈️ ⚡ 🌩️
        lightning,electric,shock,bolt ⚡ 🌩️
        wind,windy,breeze,gust 💨 🌬️
        cloud,cloudy,overcast ☁️ ⛅
        rainbow,rainbows 🌈 ✨
        weather,forecast 🌤️ 🌦️ 🌡️
        hurricane,tornado,cyclone 🌪️ 🌀
        fireworks,sparkler 🎆 🎇
        tree,trees,forest,woods 🌳 🌲 🍃
        plant,plants,garden,gardening,potted 🪴 🌱 🌿
        flower,flowers,bloom,bouquet 🌸 💐 🌺
        rose,roses 🌹 💐
        sunflower 🌻 ☀️
        tulip 🌷 🌸
        cactus,desert 🌵 🏜️
        mushroom,mushrooms,shroom 🍄 🍄‍🟫
        leaf,leaves,foliage 🍃 🍂 🌿
        fall,autumn 🍂 🍁 🎃
        spring,blossom 🌷 🌸 🐝
        summer,heatwave ☀️ 🏖️ 🕶️
        winter,icy ❄️ ⛄ 🧣
        earth,world,planet,globe 🌍 🌎 🌏
        space,galaxy,cosmos,universe,nebula 🌌 🪐 🚀
        rocket,rocketship,launch,blastoff 🚀 🛸
        beach,sand,shore,coast 🏖️ 🌊 ☀️
        ocean,sea,waves,surf,surfing 🌊 🏄 🐚
        mountain,mountains,hike,hiking,trail,summit ⛰️ 🏔️ 🥾
        camp,camping,tent,bonfire,campfire ⛺ 🏕️ 🔥
        island,tropical,paradise 🏝️ 🌴 🥥
        dog,dogs,puppy,pup,doggo,pupper,hound 🐶 🐕 🐾
        cat,cats,kitty,kitten,meow,purr 🐱 🐈 🐾
        vet,pet,pets 🐾 🐶 🐱
        bird,birds,chirp 🐦 🕊️ 🪶
        phoenix,reborn 🐦‍🔥 🔥
        eagle,hawk 🦅
        owl,owls 🦉 🌙
        duck,duckling 🦆
        goose,swan 🪿 🦢
        parrot,flamingo,peacock 🦜 🦩 🦚
        penguin 🐧 ❄️
        horse,pony,unicorn 🐴 🐎 🦄
        cow,moo,milk 🐄 🐮 🥛
        pig,piggy,oink 🐷 🐖
        chicken,rooster,hen 🐔 🍗 🐣
        bear,teddy 🐻 🧸 🐻‍❄️
        bunny,rabbit,hop 🐰 🐇 🥕
        mouse,rat,hamster 🐭 🐹 🧀
        monkey,ape,gorilla 🐒 🐵 🙈
        lion,roar 🦁 👑
        tiger 🐯 🐅
        fox,foxy 🦊
        wolf,howl 🐺 🌕
        panda 🐼 🎋
        koala,sloth,otter 🐨 🦥 🦦
        raccoon,hedgehog,squirrel,deer 🦝 🦔 🐿️ 🦌
        giraffe,elephant,zebra,hippo,rhino 🦒 🐘 🦓
        dragon,wyvern 🐉 🐲 🔥
        snake,serpent 🐍
        turtle,tortoise 🐢
        frog,toad 🐸 🪷
        bee,honey,bumblebee 🐝 🍯
        butterfly,moth,ladybug,snail 🦋 🐞 🐌
        spider,web,bug,bugs 🕷️ 🕸️ 🐛
        shark,jaws 🦈 🌊
        whale,dolphin,seal 🐳 🐬 🦭
        octopus,squid,jellyfish,coral 🐙 🪼 🪸
        crab,lobster,shrimp 🦀 🦞 🦐
        fish,fishing,aquarium 🐟 🐠 🎣
        dinosaur,dino,trex 🦖 🦕
        bat,vampire 🦇 🧛
        food,hungry,starving,eat,eating,feast 🍽️ 😋 🍴
        yum,yummy,delicious,tasty,scrumptious,mouthwatering 😋 🤤 👌
        snack,snacks,munchies 🍿 🥨 🍪
        brunch,breakfast 🍳 🥞 🥐
        lunch 🥪 🥗 🌯
        dinner,supper 🍽️ 🍝 🥩
        dessert,sweets,treat 🍰 🍨 🍩
        pizza,slice 🍕
        burger,hamburger,cheeseburger 🍔 🍟
        fries,chips 🍟
        hotdog,corn 🌭 🌽
        taco,tacos 🌮 🌶️
        burrito,wrap 🌯
        nachos,guac,guacamole,avocado,salsa 🥑 🌮 🌶️
        sushi,sashimi,bento 🍣 🍱 🥢
        ramen,noodles,pho,udon 🍜 🥢
        dumpling,dumplings,gyoza 🥟 🥢
        curry,rice 🍛 🍚
        spaghetti,pasta,macaroni 🍝 🧀
        bread,toast,baguette 🍞 🥖 🧈
        croissant,bagel,pretzel,waffle,pancake,pancakes 🥐 🥯 🧇
        sandwich,sub,panini 🥪
        salad,veggies,healthy 🥗 🥦 🥑
        soup,stew,chili,broth 🍲 🥣
        steak,meat,beef,ribs 🥩 🍖
        bacon,ham 🥓 🍳
        wings,drumstick 🍗 🔥
        egg,eggs,omelette 🥚 🍳
        bbq,barbecue,grill,grilling 🍖 🔥 🌭
        cheese,cheesy,fondue 🧀 🫕
        popcorn,cinema 🍿 🎬
        cookie,cookies,biscuit,brownie 🍪 🍫
        donut,doughnut 🍩 ☕
        candy,lollipop,gummy 🍬 🍭
        chocolate,cocoa 🍫 🍪
        icecream,gelato,sundae,popsicle 🍦 🍨 🍧
        pie,muffin,pastry 🥧 🧁 🥐
        apple,apples 🍎 🍏
        banana,bananas 🍌
        orange,tangerine,citrus 🍊 🍋
        lemon,lemonade 🍋 🥤
        lime,margarita 🍋‍🟩 🍸
        strawberry,berry,berries,blueberry 🍓 🫐
        grapes,vineyard 🍇 🍷
        watermelon,melon 🍉 🍈
        peach,peaches 🍑
        cherry,cherries 🍒
        pineapple,mango,coconut,kiwi 🍍 🥭 🥥
        pepper,spicy,jalapeno 🌶️ 🔥
        coffee,latte,espresso,cappuccino,caffeine ☕ 🧋
        tea,matcha,chai,teapot 🍵 🫖 🧋
        boba,bubbletea 🧋
        milk,milkshake 🥛 🥤
        water,hydrate,hydration,thirsty 💧 🚰 🥤
        juice,smoothie,soda,seltzer 🧃 🥤 🧋
        beer,beers,brewery,ipa,pint 🍺 🍻
        wine,merlot,vino 🍷 🍇
        cocktail,drink,drinks,bar,martini,whiskey,tequila,mimosa 🍸 🍹 🥃
        cheers,salut,prost 🥂 🍻 🍾
        champagne,bubbly,prosecco 🍾 🥂 🎉
        home,house,apartment,rent,moving 🏠 🏡 🔑
        work,job,office,career,shift,hustle 💼 💻 ☕
        meeting,zoom,standup,presentation 📅 💻 📞
        deadline,urgent,asap ⏰ ❗ 🔥
        school,class,college,university,campus,grad,graduation 🏫 🎓 📚
        study,studying,homework,exam,test,quiz 📚 ✏️ 📝
        book,books,read,reading,novel,library 📖 📚 🔖
        write,writing,note,notes,journal,diary ✍️ 📝 📓
        pen,pencil ✏️ 🖊️
        teacher,professor 👩‍🏫 🍎
        science,lab,chemistry,biology,experiment 🔬 🧪 🧬
        math,calculate,numbers 🔢 🧮 📐
        computer,laptop,mac,pc,desktop 💻 🖥️
        keyboard,type,typing ⌨️ 💻
        code,coding,programming,dev,developer,debug,bugfix 💻 👩‍💻 🛠️
        phone,call,calling,iphone,cell 📱 📞 ☎️
        text,texting,message,dm,chat,chatting 💬 📱 ✉️
        email,mail,inbox,newsletter ✉️ 📧 📬
        package,delivery,amazon,shipped,shipping,parcel 📦 🚚 📬
        groceries,grocery,supermarket,errands 🛒 🛍️ 🥕
        laundry,cleaning,chores,dishes,tidy 🧺 🧹 🫧
        cooking,cook,chef,recipe,kitchen 🍳 👨‍🍳 🔪
        baking,bake,baker 🧁 🥐 🍪
        camera,photo,picture,pic,selfie,snapshot 📷 📸 🖼️
        video,movie,film,cinema,netflix,streaming 🎬 🎥 🍿
        tv,television,show,binge 📺 🛋️ 🍿
        podcast,podcasts,radio,mic,microphone 🎙️ 🎧 📻
        music,song,songs,playlist,tunes,jamming 🎵 🎶 🎧
        concert,festival,gig,live 🎤 🎸 🎟️
        sing,singing,karaoke 🎤 🎶
        guitar,rock 🎸 🤘
        piano,keys 🎹 🎵
        drum,drums,beat 🥁 🎵
        headphones,airpods,earbuds 🎧 🎵
        game,games,gaming,gamer,xbox,playstation,switch 🎮 🕹️ 🏆
        chess,boardgame,dice,cards ♟️ 🎲 🃏
        win,won,winner,winning,victory,champion,champ 🏆 🥇 🎉
        medal,first,second,third 🥇 🥈 🥉
        lose,lost,defeat 😞 💔
        soccer,futbol ⚽ 🥅
        football,nfl,touchdown 🏈 🏟️
        basketball,nba,hoops 🏀
        baseball,mlb ⚾ 🏟️
        tennis,pickleball 🎾 🏓
        golf ⛳ 🏌️
        bowling,skating,ski,skiing,snowboard,climbing 🎳 ⛸️ 🎿
        art,paint,painting,draw,drawing,sketch,craft 🎨 🖌️ ✏️
        knit,knitting,sew,sewing,yarn 🧶 🪡
        shopping,shop,mall,sale,deal,bargain 🛍️ 🛒 🏷️
        money,cash,paid,pay,payday,salary,bonus,bills,budget 💰 💵 💸
        rich,wealthy,millionaire,stonks 🤑 💰 📈
        bank,savings,invest 🏦 💰 💳
        card,credit,debit,receipt 💳 🧾
        car,drive,driving,traffic,commute,uber,lyft 🚗 🚙 🚦
        gas,fuel,ev,charging ⛽ 🔋 🚗
        bus,subway,metro 🚌 🚇
        train,rail 🚆 🚄
        plane,flight,fly,flying,airport,jet ✈️ 🛫 🧳
        travel,trip,vacation,vacay,getaway,hotel 🧳 ✈️ 🏖️
        map,directions,gps,navigate 🗺️ 🧭 📍
        boat,ship,cruise,yacht,sail,sailing 🚢 ⛵ 🛥️
        police,cop,cops,siren 🚓 👮 🚨
        firefighter,firetruck 🚒 🧑‍🚒
        ambulance 🚑 🚨
        city,downtown,skyline 🏙️ 🌆 🌃
        time,clock,schedule,calendar ⏰ 🕒 📅
        late,hurry,rush,tardy ⏰ 🏃 💨
        wait,waiting,patience,loading ⏳ ⌛
        soon,later,upcoming 🔜 ⏳
        new,fresh,brandnew 🆕 ✨
        free,gratis 🆓 🎉
        top,peak,goat 🔝 🐐 🏆
        up,higher,rising ⬆️ 📈
        down,lower,drop ⬇️ 📉
        check,done,finished,complete,completed,approved ✅ ✔️ 🎉
        wrong,fail,failed,error,nope ❌ 🚫
        warning,careful,caution,alert,danger ⚠️ 🚨 ❗
        stop,halt,pause 🛑 ✋
        question,why,what,how ❓ 🤔
        important,urgent,priority ❗ ⚠️ 📌
        secret,shh,shhh,quiet,whisper,hush 🤫 🤐 🔇
        lock,locked,private,security,password 🔒 🔐 🛡️
        key,unlock 🔑 🗝️
        bomb,boom,explode,explosion 💣 💥
        gun,watergun 🔫
        knife,blade 🔪
        tool,tools,fix,repair,diy,build,building 🔧 🛠️ 🔨
        light,lamp,bulb,bright 💡 🔦 ✨
        candle,candles 🕯️ ✨
        battery,charge,charging,lowbattery 🔋 🪫 ⚡
        trash,garbage,rubbish,dumpster 🗑️ 🚮
        haircut,hair,salon,barber 💇 💈 ✂️
        nails,manicure,pedicure 💅 ✨
        makeup,lipstick,skincare,beauty 💄 🧴 🪞
        spa,massage,sauna,bath,bubblebath 💆 🛁 🫧
        outfit,ootd,dress,fashion,style,clothes 👗 👔 🕶️
        shoes,sneakers,heels,boots 👟 👠 🥾
        glasses,shades,sunglasses 😎 👓 🕶️
        umbrella,raincoat ☔ ☂️
        backpack,purse,bag 🎒 👜 🧳
        christmas,xmas,yuletide 🎄 🎅 🎁
        santa,elf 🎅 🤶 🎄
        halloween,spooky,scary,october 🎃 👻 🦇
        pumpkin,spice 🎃 🍂
        thanksgiving,turkey 🦃 🍂 🥧
        easter,egg,eggs 🐣 🐰 🥚
        valentine,valentines,romance,romantic 💘 🌹 ❤️
        newyear,nye 🎆 🥳 🥂
        holiday,holidays,festive 🎄 🎉 ✨
        weekend,saturday,sunday 🎉 🛋️ ☀️
        monday,mondays 😩 ☕ 🫩
        tuesday,wednesday,thursday 📅 ☕
        friday,tgif 🎉 🍻 🥳
        morning,sunrise,dawn 🌅 ☀️ ☕
        afternoon 🌤️ ☕
        evening,sunset,dusk 🌇 🌆 ✨
        goodnight,gn,nighty 🌙 😴 ✨
        crown,king,queen,royal,royalty 👑 ✨ 💎
        diamond,gem,crystal,bling 💎 💍 ✨
        brag,boast,proud 💪 😎 🥹
        nerd,geek,nerdy,geeky 🤓 💻 📚
        sus,suspicious,sketchy,shady 🤨 👀 🕵️
        cap,lie,lying,liar 🧢 🤥
        nocap,fr,frfr,legit,valid,real 💯 🙌 ✅
        slay,slaying,iconic,queen,fierce,ate 💅 ✨ 👑
        vibe,vibes,vibing,aesthetic ✨ 😌 🪩
        mood,relatable 😌 🫠 💀
        bruh,bro,smh,sigh 🤦 😮‍💨 💀
        facepalm 🤦
        shrug,whatever,meh 🤷 😒
        eyeroll,seriously 🙄 😒
        wink,flirt,flirting 😉 😘 😏
        tease,teasing,cheeky 😜 😏
        silly,goofy,dorky,derpy 🤪 😜 🙃
        crazy,insane,wild,unhinged,chaotic,feral 🤪 🤯 🔥
        mindblown,whoa 🤯 💥
        cringe,yikes,oof,yikess 😬 🫣 💀
        awkward,awk,uncomfortable 😬 😅 🫠
        relieved,phew,finally 😮‍💨 😌 🙌
        calm,peace,peaceful,serene 😌 ☮️ ✌️
        sweet,aww,awww,wholesome 🥰 🥹 🫶
        sheesh,bet,rizz,based,goat 🔥 😮‍💨 🐐
        cooked,doomed,rip 💀 🔥 😭
        lowkey,highkey 👀 🤫 💯
        delulu 🤡 ✨ 🫠
        pride,lgbt,lgbtq 🏳️‍🌈 🌈 ❤️
        trans,transgender 🏳️‍⚧️ 🩵 🩷
        hundredpercent 💯
        target,goal,goals,focus 🎯 🏆
        red ❤️ 🔴 🌹
        pink 🩷 🌸 🎀
        orange 🧡 🟠 🍊
        yellow 💛 🟡 🌻
        green 💚 🟢 🌿
        blue 💙 🩵 🔵
        purple,violet 💜 🟣 🍇
        black 🖤 ⚫
        white 🤍 ⚪
        brown 🤎 🟤
        grey,gray 🩶
        gold,silver 🥇 🥈 ✨
        """
}
