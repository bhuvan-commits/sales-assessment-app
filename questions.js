const tests = [
  {
    id: "aptitude",
    title: "Aptitude Test",
    durationMinutes: 15,
    instructions: "Answer each question without using a calculator.",
    questions: [
      {
        id: "apt-01",
        prompt: "A salesperson has a monthly target of AED 120,000. By mid-month, they have closed AED 54,000. What percentage of the target is completed?",
        options: ["35%", "40%", "45%", "50%"],
        answer: 2
      },
      {
        id: "apt-02",
        prompt: "If 8 leads produce 2 sales, how many sales are expected from 40 similar leads?",
        options: ["6", "8", "10", "12"],
        answer: 2
      },
      {
        id: "apt-03",
        prompt: "A product costs AED 800 and is sold for AED 1,000. What is the profit margin on selling price?",
        options: ["20%", "25%", "30%", "40%"],
        answer: 0
      },
      {
        id: "apt-04",
        prompt: "Choose the next number: 3, 6, 12, 24, __",
        options: ["30", "36", "42", "48"],
        answer: 3
      },
      {
        id: "apt-05",
        prompt: "A client meeting is at 2:30 PM and travel takes 45 minutes. What is the latest safe departure time if you want to arrive 10 minutes early?",
        options: ["1:25 PM", "1:35 PM", "1:45 PM", "1:55 PM"],
        answer: 1
      },
      {
        id: "apt-06",
        prompt: "A sales package is discounted from AED 5,000 to AED 4,250. What is the discount percentage?",
        options: ["12%", "15%", "18%", "20%"],
        answer: 1
      },
      {
        id: "apt-07",
        prompt: "Which number is the smallest?",
        options: ["0.29", "0.31", "0.209", "0.291"],
        answer: 2
      },
      {
        id: "apt-08",
        prompt: "A sales executive makes 60 calls and reaches 24 people. What is the contact rate?",
        options: ["30%", "35%", "40%", "45%"],
        answer: 2
      },
      {
        id: "apt-09",
        prompt: "If revenue rises from AED 80,000 to AED 100,000, what is the increase?",
        options: ["20%", "22.5%", "25%", "30%"],
        answer: 2
      },
      {
        id: "apt-10",
        prompt: "A customer pays AED 1,200 in 3 equal installments. What is each installment?",
        options: ["AED 300", "AED 350", "AED 400", "AED 450"],
        answer: 2
      }
    ]
  },
  {
    id: "english",
    title: "English Test",
    durationMinutes: 15,
    instructions: "Choose the best professional English answer.",
    questions: [
      {
        id: "eng-01",
        prompt: "Choose the most professional sentence.",
        options: [
          "I am writing to follow up on our meeting.",
          "I write for follow our meeting.",
          "I am write to following meeting.",
          "I following up meeting you."
        ],
        answer: 0
      },
      {
        id: "eng-02",
        prompt: "Which word best completes the sentence? 'Please let me know if you need any ____ information.'",
        options: ["farther", "further", "future", "fast"],
        answer: 1
      },
      {
        id: "eng-03",
        prompt: "Select the correct sentence.",
        options: [
          "He have three years of sales experience.",
          "He has three years of sales experience.",
          "He having three years of sales experience.",
          "He has three year of sales experience."
        ],
        answer: 1
      },
      {
        id: "eng-04",
        prompt: "What is the best response to a client who says the price is too high?",
        options: [
          "That is the price, take it or leave it.",
          "I understand. May I explain the value included in this package?",
          "You are wrong about the price.",
          "Other clients do not complain."
        ],
        answer: 1
      },
      {
        id: "eng-05",
        prompt: "Choose the correct spelling.",
        options: ["Recieve", "Receive", "Receeve", "Receve"],
        answer: 1
      },
      {
        id: "eng-06",
        prompt: "Choose the best closing line for a business email.",
        options: ["Reply fast.", "Waiting.", "I look forward to hearing from you.", "Send answer."],
        answer: 2
      },
      {
        id: "eng-07",
        prompt: "Which sentence is clearest?",
        options: [
          "The proposal was sent to the client yesterday.",
          "Yesterday proposal sent client.",
          "Client proposal yesterday was send.",
          "The proposal send to client yesterday."
        ],
        answer: 0
      },
      {
        id: "eng-08",
        prompt: "What does 'objection' usually mean in sales?",
        options: ["A customer question or concern", "A signed agreement", "A product feature", "A discount code"],
        answer: 0
      },
      {
        id: "eng-09",
        prompt: "Choose the correct phrase.",
        options: ["Thank you for your time.", "Thank you for you time.", "Thanks you for time.", "Thanking for your time."],
        answer: 0
      },
      {
        id: "eng-10",
        prompt: "Select the most polite request.",
        options: [
          "Send me your documents now.",
          "Could you please share the required documents?",
          "Give documents.",
          "You must send document."
        ],
        answer: 1
      }
    ]
  },
  {
    id: "disc",
    title: "DISC Assessment",
    durationMinutes: 15,
    instructions: "For each group, choose one statement that is Most Like You and one different statement that is Least Like You. Answer quickly and honestly.",
    questions: [
      {
        id: "disc-01",
        prompt: "Group 1",
        options: ["People look up to me", "I tend to be a kind person", "I accept life as it comes", "People say I have a strong personality"],
        traits: ["I", "S", "C", "D"]
      },
      {
        id: "disc-02",
        prompt: "Group 2",
        options: ["I find it difficult to relax", "I have a very wide circle of friends", "I am always ready to help others", "I like to behave correctly"],
        traits: ["D", "I", "S", "C"]
      },
      {
        id: "disc-03",
        prompt: "Group 3",
        options: ["I tend to do what I am told", "I like things to be very neat and tidy", "People can't put me down", "I enjoy having fun"],
        traits: ["C", "C", "D", "I"]
      },
      {
        id: "disc-04",
        prompt: "Group 4",
        options: ["I respect my elders and those in authority", "I am always willing to do new things and take a risk", "I believe things will go well", "I am always willing to help"],
        traits: ["C", "D", "I", "S"]
      },
      {
        id: "disc-05",
        prompt: "Group 5",
        options: ["I am a neat and orderly person", "I am very active, both at work and play", "I am a very calm and placid person", "I generally get my own way"],
        traits: ["C", "I", "S", "D"]
      },
      {
        id: "disc-06",
        prompt: "Group 6",
        options: ["I am very contented with life", "I tend to trust people", "I like peace and quiet", "I have a very positive attitude"],
        traits: ["S", "I", "C", "I"]
      },
      {
        id: "disc-07",
        prompt: "Group 7",
        options: ["I have a great deal of will power", "I always take notice of what other people say", "I try to be obliging", "I am always cheerful"],
        traits: ["D", "C", "S", "I"]
      },
      {
        id: "disc-08",
        prompt: "Group 8",
        options: ["I am self-confident", "People say I am a sympathetic type", "I have a tolerant attitude towards life", "I am an assertive person"],
        traits: ["D", "S", "C", "D"]
      },
      {
        id: "disc-09",
        prompt: "Group 9",
        options: ["I never lose my temper", "I like things to be precise and correct", "I am very sure of myself", "I enjoy having a laugh and a joke"],
        traits: ["S", "C", "D", "I"]
      },
      {
        id: "disc-10",
        prompt: "Group 10",
        options: ["My behaviour is well disciplined", "People see me as being helpful", "I am always on the move", "I persevere until I get what I want"],
        traits: ["C", "S", "I", "D"]
      },
      {
        id: "disc-11",
        prompt: "Group 11",
        options: ["I enjoy competition", "I do not treat life too seriously", "I always consider others", "I am an agreeable type"],
        traits: ["D", "I", "S", "S"]
      },
      {
        id: "disc-12",
        prompt: "Group 12",
        options: ["I am very persuasive", "I see myself as a gentle person", "I am a very modest type", "I often come up with original ideas"],
        traits: ["I", "S", "C", "D"]
      },
      {
        id: "disc-13",
        prompt: "Group 13",
        options: ["I am very helpful towards others", "I don't like tempting fate", "I don't give up easily", "People like my company"],
        traits: ["S", "C", "D", "I"]
      },
      {
        id: "disc-14",
        prompt: "Group 14",
        options: ["I tend to be a cautious person", "I am a very determined person", "I am good at convincing people", "I tend to be a friendly person"],
        traits: ["C", "D", "I", "S"]
      },
      {
        id: "disc-15",
        prompt: "Group 15",
        options: ["I don't scare easily", "People find my company stimulating", "I am always willing to follow orders", "I am a rather shy person"],
        traits: ["D", "I", "C", "S"]
      },
      {
        id: "disc-16",
        prompt: "Group 16",
        options: ["I am very willing to change my opinion", "I like a good argument", "I tend to be an easy-going type", "I always look on the bright side of life"],
        traits: ["S", "D", "S", "I"]
      },
      {
        id: "disc-17",
        prompt: "Group 17",
        options: ["I am a very social sort of person", "I am very patient", "I am a very self-sufficient sort of person", "I rarely raise my voice"],
        traits: ["I", "S", "D", "C"]
      },
      {
        id: "disc-18",
        prompt: "Group 18",
        options: ["I am always ready and willing", "I am always keen to try new things", "I don't like arguments", "People describe me as high spirited"],
        traits: ["I", "D", "C", "I"]
      },
      {
        id: "disc-19",
        prompt: "Group 19",
        options: ["I enjoy taking a chance", "I tend to be very receptive to other people's ideas", "I am always polite and courteous", "I am a moderate rather than an extreme person"],
        traits: ["D", "S", "C", "S"]
      },
      {
        id: "disc-20",
        prompt: "Group 20",
        options: ["I tend to be a forgiving type", "I am a sensitive person", "I have a lot of energy and vigour", "I can mix with anybody"],
        traits: ["S", "C", "D", "I"]
      },
      {
        id: "disc-21",
        prompt: "Group 21",
        options: ["I enjoy chatting with people", "I control my emotions", "I am very conventional in my outlook", "I make decisions quickly"],
        traits: ["I", "C", "C", "D"]
      },
      {
        id: "disc-22",
        prompt: "Group 22",
        options: ["I tend to keep my feelings to myself", "Accuracy is very important to me", "I like to speak my mind", "I am very friendly"],
        traits: ["C", "C", "D", "I"]
      },
      {
        id: "disc-23",
        prompt: "Group 23",
        options: ["I like to handle things with diplomacy", "I am very daring", "Most people find me acceptable", "I feel satisfied with life"],
        traits: ["S", "D", "I", "S"]
      },
      {
        id: "disc-24",
        prompt: "Group 24",
        options: ["I am obedient", "I am always willing to have a go", "Loyalty is one of my strengths", "I have a good deal of charm"],
        traits: ["C", "I", "S", "I"]
      },
      {
        id: "disc-25",
        prompt: "Group 25",
        options: ["I tend to be an aggressive type", "I am good fun and have a lot of personality", "People tend to see me as an easy touch", "I tend to be rather timid"],
        traits: ["D", "I", "S", "C"]
      },
      {
        id: "disc-26",
        prompt: "Group 26",
        options: ["I am good at motivating people", "Patience is one of my major strengths", "I am careful to say the right thing", "I have a strong desire to win"],
        traits: ["I", "S", "C", "D"]
      },
      {
        id: "disc-27",
        prompt: "Group 27",
        options: ["People find me easy to get on with", "I get a lot of satisfaction from helping others", "I always think things through", "I prefer to get things done now rather than later"],
        traits: ["I", "S", "C", "D"]
      },
      {
        id: "disc-28",
        prompt: "Group 28",
        options: ["I am good at analysing situations", "I get restless quickly", "I think about how my decisions might affect others", "People see me as relaxed and easy-going"],
        traits: ["C", "D", "S", "I"]
      }
    ]
  }
];

module.exports = { tests };
