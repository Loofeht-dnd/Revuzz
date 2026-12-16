/* ============================================================
   BMSH2601 Pre-Test / Post-Test handout   (temporary)

   Adds ONE handout to each student's account the first time they open the
   game after logging in: "BMSH2601 Pre/Post Test". It holds the 25 questions
   and answers, so it can be picked in Play like any other handout.
   It also makes long scenario questions fit on a phone screen.

   TO REVERT after the session:
     1. Set ENABLED to false below (or delete this file and its <script>
        tag at the end of Revuzz-online.html). Nothing is added or resized.
     2. Handouts already added stay in each account until deleted there
        (Create -> Handouts -> trash icon).
   ============================================================ */
(function () {
  'use strict';
  var ENABLED = true;
  if (!ENABLED) return;

  /* Two sets with the SAME options and correct answers: the original wording,
     and a reworded version (only the question text changes). The game treats
     a[0] as the correct option and shuffles them on screen. */
  var SETS = [
 {
  "id": "",
  "title": "BMSH2601 Pre/Post Test",
  "body": "BMSH2601 PRE-TEST / POST-TEST QUESTIONNAIRE\nSTI College\n\nThe Nature and Concept of Entrepreneurship (items 1-12); Needs Assessment and Opportunity Identification (items 13-25).\nSame 25 items and same correct answers as the original test.\n\n1. Which economist described entrepreneurship as the “process of creative destruction”?\nA. Richard Cantillon\nB. Joseph Schumpeter\nC. Israel Kirzner\nD. John Elkington\nAnswer: B. Joseph Schumpeter\n\n2. Which statement best describes an entrepreneur?\nA. A person who only manages an established business\nB. An individual who identifies a market gap or problem and starts a business to solve it\nC. A person who avoids all financial risk\nD. A person who sells only physical products\nAnswer: B. An individual who identifies a market gap or problem and starts a business to solve it\n\n3. Which motivation refers to an entrepreneur’s desire to be their own supervisor and set their own objectives?\nA. Legacy\nB. Social impact\nC. Autonomy\nD. Financial success\nAnswer: C. Autonomy\n\n4. A person buys an existing local store and focuses on stable income and efficient daily operations. This person is acting mainly as a:\nA. Business owner\nB. Scalable startup entrepreneur\nC. Innovative entrepreneur\nD. Social entrepreneur\nAnswer: A. Business owner\n\n5. Which trait enables an entrepreneur to adjust strategies when market conditions or customer preferences change?\nA. Persistence\nB. Adaptability\nC. Decisiveness\nD. Curiosity\nAnswer: B. Adaptability\n\n6. A new business hires local residents, helping reduce unemployment. Which societal role of entrepreneurship does this demonstrate?\nA. Market dynamics\nB. Balanced regional development\nC. Job creation\nD. Standard of living\nAnswer: C. Job creation\n\n7. A venture is designed from the beginning for rapid growth, high profit margins, and a repeatable business model. What type is it based on organizational scope?\nA. Small business entrepreneurship\nB. Intrapreneurship\nC. Large company entrepreneurship\nD. Scalable startup entrepreneurship\nAnswer: D. Scalable startup entrepreneurship\n\n8. An employee develops a new project or innovative idea within the company where they already work. This is an example of:\nA. Buyer entrepreneurship\nB. Intrapreneurship/corporate entrepreneurship\nC. Imitative entrepreneurship\nD. Hustler entrepreneurship\nAnswer: B. Intrapreneurship/corporate entrepreneurship\n\n9. An entrepreneur creates a business that prioritizes positive social or environmental change, sometimes over financial gains. What type is described?\nA. Social entrepreneurship\nB. Buyer entrepreneurship\nC. Small business entrepreneurship\nD. Imitative entrepreneurship\nAnswer: A. Social entrepreneurship\n\n10. A founder carefully tests an idea, plans for possible problems, and takes a risk only when the potential reward justifies it. Which misconception does this challenge?\nA. Entrepreneurs are born, not made\nB. You need a lot of money to start\nC. Entrepreneurs are fearless risk-takers\nD. A co-founder is necessary\nAnswer: C. Entrepreneurs are fearless risk-takers\n\n11. A clothing seller clearly discloses the actual product quality, prices, shipping fees, and return policy. Which ethical principle is most directly shown?\nA. Accountability\nB. Transparency\nC. Persistence\nD. Autonomy\nAnswer: B. Transparency\n\n12. An entrepreneur chooses an action because it will produce the greatest overall benefit for the largest number of people. Which ethical decision-making framework is being used?\nA. Virtue Ethics\nB. Rights-Based Framework\nC. Deontological Framework\nD. Utilitarian Framework\nAnswer: D. Utilitarian Framework\n\n13. A community wants to understand why residents have difficulty accessing affordable transportation. What is the main purpose of conducting a needs assessment?\nA. To promote a product before identifying a problem\nB. To analyze gaps, their causes and effects, and possible solutions\nC. To guarantee that a new business will earn a profit\nD. To select a business name and logo\nAnswer: B. To analyze gaps, their causes and effects, and possible solutions\n\n14. Which needs assessment tool uses structured questions to collect data from many respondents and is suitable for statistical analysis?\nA. Focus Group Discussion\nB. Observation\nC. Surveys and Questionnaires\nD. One-on-One Interviews\nAnswer: C. Surveys and Questionnaires\n\n15. An entrepreneur speaks in depth with community leaders to explore personal experiences and underlying causes that a survey may miss. Which tool is being used?\nA. Secondary Research\nB. Interviews\nC. Fishbone Diagram\nD. Observation\nAnswer: B. Interviews\n\n16. A small group of 6–12 people discusses a community issue to generate ideas and identify agreement or disagreement. This is called:\nA. Focus Group Discussion\nB. Secondary Research\nC. Survey\nD. Tree Analysis\nAnswer: A. Focus Group Discussion\n\n17. An entrepreneur studies census data, public records, reports, and previous studies instead of collecting new responses. Which method is this?\nA. Observation\nB. Interview\nC. Secondary Research\nD. Focus Group Discussion\nAnswer: C. Secondary Research\n\n18. In a Fishbone Diagram, what does the “head” represent?\nA. The proposed product\nB. The specific problem or effect being examined\nC. The available budget\nD. The final business opportunity\nAnswer: B. The specific problem or effect being examined\n\n19. In Tree Analysis, the roots and branches represent which of the following?\nA. Roots are symptoms; branches are causes\nB. Roots are solutions; branches are resources\nC. Roots are causes; branches are symptoms or effects\nD. Roots are customers; branches are competitors\nAnswer: C. Roots are causes; branches are symptoms or effects\n\n20. What is the correct order of the Needs Assessment Tool Process?\nA. Choose tools; define scope; convert insights; gather information; analyze data\nB. Define scope and objective; gather existing information; choose tools; analyze and prioritize data; convert insights into business opportunities\nC. Gather information; analyze data; define scope; choose tools; create a product\nD. Define scope; create a prototype; pitch the product; gather information; evaluate sales\nAnswer: B. Define scope and objective; gather existing information; choose tools; analyze and prioritize data; convert insights into business opportunities\n\n21. A business idea is created after an entrepreneur notices a daily frustration and develops a solution to address it. Which lens of idea generation is this?\nA. Solution-First\nB. Problem-First\nC. Cross-Pollination\nD. Internet Trend Translation\nAnswer: B. Problem-First\n\n22. An entrepreneur combines a successful concept from ride-sharing with a different industry, such as home cleaning. Which source of product ideas does this demonstrate?\nA. Pain Point Audit\nB. Personal Experience Mind Mapping\nC. Cross-Pollination\nD. Internet Trend Translation\nAnswer: C. Cross-Pollination\n\n23. An entrepreneur removes unnecessary features from an existing product to make it simpler and less expensive. Which SCAMPER approach is being applied?\nA. Substitute\nB. Modify\nC. Put to another use\nD. Eliminate\nAnswer: D. Eliminate\n\n24. A bottle’s double-walled stainless-steel construction and 500 ml capacity are listed in its product description. These details are examples of:\nA. Benefits\nB. Features\nC. Target market\nD. Competitive advantage\nAnswer: B. Features\n\n25. A business creates a working early model of an app, lets users test it, gathers feedback, and improves it before launch. Which process is being demonstrated?\nA. Product pitching\nB. Secondary research\nC. Product prototyping\nD. Tree Analysis **STI COLLEGE** **BMSH2601**\nAnswer: C. Product prototyping",
  "questions": [
   {
    "t": "mc",
    "q": "Which economist described entrepreneurship as the “process of creative destruction”?",
    "a": [
     "Joseph Schumpeter",
     "Richard Cantillon",
     "Israel Kirzner",
     "John Elkington"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "Which statement best describes an entrepreneur?",
    "a": [
     "An individual who identifies a market gap or problem and starts a business to solve it",
     "A person who only manages an established business",
     "A person who avoids all financial risk",
     "A person who sells only physical products"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "Which motivation refers to an entrepreneur’s desire to be their own supervisor and set their own objectives?",
    "a": [
     "Autonomy",
     "Legacy",
     "Social impact",
     "Financial success"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "A person buys an existing local store and focuses on stable income and efficient daily operations. This person is acting mainly as a:",
    "a": [
     "Business owner",
     "Scalable startup entrepreneur",
     "Innovative entrepreneur",
     "Social entrepreneur"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "Which trait enables an entrepreneur to adjust strategies when market conditions or customer preferences change?",
    "a": [
     "Adaptability",
     "Persistence",
     "Decisiveness",
     "Curiosity"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "A new business hires local residents, helping reduce unemployment. Which societal role of entrepreneurship does this demonstrate?",
    "a": [
     "Job creation",
     "Market dynamics",
     "Balanced regional development",
     "Standard of living"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "A venture is designed from the beginning for rapid growth, high profit margins, and a repeatable business model. What type is it based on organizational scope?",
    "a": [
     "Scalable startup entrepreneurship",
     "Small business entrepreneurship",
     "Intrapreneurship",
     "Large company entrepreneurship"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "An employee develops a new project or innovative idea within the company where they already work. This is an example of:",
    "a": [
     "Intrapreneurship/corporate entrepreneurship",
     "Buyer entrepreneurship",
     "Imitative entrepreneurship",
     "Hustler entrepreneurship"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "An entrepreneur creates a business that prioritizes positive social or environmental change, sometimes over financial gains. What type is described?",
    "a": [
     "Social entrepreneurship",
     "Buyer entrepreneurship",
     "Small business entrepreneurship",
     "Imitative entrepreneurship"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "A founder carefully tests an idea, plans for possible problems, and takes a risk only when the potential reward justifies it. Which misconception does this challenge?",
    "a": [
     "Entrepreneurs are fearless risk-takers",
     "Entrepreneurs are born, not made",
     "You need a lot of money to start",
     "A co-founder is necessary"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "A clothing seller clearly discloses the actual product quality, prices, shipping fees, and return policy. Which ethical principle is most directly shown?",
    "a": [
     "Transparency",
     "Accountability",
     "Persistence",
     "Autonomy"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "An entrepreneur chooses an action because it will produce the greatest overall benefit for the largest number of people. Which ethical decision-making framework is being used?",
    "a": [
     "Utilitarian Framework",
     "Virtue Ethics",
     "Rights-Based Framework",
     "Deontological Framework"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "A community wants to understand why residents have difficulty accessing affordable transportation. What is the main purpose of conducting a needs assessment?",
    "a": [
     "To analyze gaps, their causes and effects, and possible solutions",
     "To promote a product before identifying a problem",
     "To guarantee that a new business will earn a profit",
     "To select a business name and logo"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "Which needs assessment tool uses structured questions to collect data from many respondents and is suitable for statistical analysis?",
    "a": [
     "Surveys and Questionnaires",
     "Focus Group Discussion",
     "Observation",
     "One-on-One Interviews"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "An entrepreneur speaks in depth with community leaders to explore personal experiences and underlying causes that a survey may miss. Which tool is being used?",
    "a": [
     "Interviews",
     "Secondary Research",
     "Fishbone Diagram",
     "Observation"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "A small group of 6–12 people discusses a community issue to generate ideas and identify agreement or disagreement. This is called:",
    "a": [
     "Focus Group Discussion",
     "Secondary Research",
     "Survey",
     "Tree Analysis"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "An entrepreneur studies census data, public records, reports, and previous studies instead of collecting new responses. Which method is this?",
    "a": [
     "Secondary Research",
     "Observation",
     "Interview",
     "Focus Group Discussion"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "In a Fishbone Diagram, what does the “head” represent?",
    "a": [
     "The specific problem or effect being examined",
     "The proposed product",
     "The available budget",
     "The final business opportunity"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "In Tree Analysis, the roots and branches represent which of the following?",
    "a": [
     "Roots are causes; branches are symptoms or effects",
     "Roots are symptoms; branches are causes",
     "Roots are solutions; branches are resources",
     "Roots are customers; branches are competitors"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "What is the correct order of the Needs Assessment Tool Process?",
    "a": [
     "Define scope and objective; gather existing information; choose tools; analyze and prioritize data; convert insights into business opportunities",
     "Choose tools; define scope; convert insights; gather information; analyze data",
     "Gather information; analyze data; define scope; choose tools; create a product",
     "Define scope; create a prototype; pitch the product; gather information; evaluate sales"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "A business idea is created after an entrepreneur notices a daily frustration and develops a solution to address it. Which lens of idea generation is this?",
    "a": [
     "Problem-First",
     "Solution-First",
     "Cross-Pollination",
     "Internet Trend Translation"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "An entrepreneur combines a successful concept from ride-sharing with a different industry, such as home cleaning. Which source of product ideas does this demonstrate?",
    "a": [
     "Cross-Pollination",
     "Pain Point Audit",
     "Personal Experience Mind Mapping",
     "Internet Trend Translation"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "An entrepreneur removes unnecessary features from an existing product to make it simpler and less expensive. Which SCAMPER approach is being applied?",
    "a": [
     "Eliminate",
     "Substitute",
     "Modify",
     "Put to another use"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "A bottle’s double-walled stainless-steel construction and 500 ml capacity are listed in its product description. These details are examples of:",
    "a": [
     "Features",
     "Benefits",
     "Target market",
     "Competitive advantage"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "A business creates a working early model of an app, lets users test it, gathers feedback, and improves it before launch. Which process is being demonstrated?",
    "a": [
     "Product prototyping",
     "Product pitching",
     "Secondary research",
     "Tree Analysis **STI COLLEGE** **BMSH2601**"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   }
  ]
 },
 {
  "id": "rw",
  "title": "BMSH2601 Pre/Post Test (Reworded)",
  "body": "BMSH2601 PRE-TEST / POST-TEST QUESTIONNAIRE (REWORDED)\nSTI College\n\nThe Nature and Concept of Entrepreneurship (items 1-12); Needs Assessment and Opportunity Identification (items 13-25).\nSame 25 items and same correct answers as the original test, with the questions reworded.\n\n1. Entrepreneurship was called the “process of creative destruction” by which economist?\nA. Richard Cantillon\nB. Joseph Schumpeter\nC. Israel Kirzner\nD. John Elkington\nAnswer: B. Joseph Schumpeter\n\n2. Which of these best defines an entrepreneur?\nA. A person who only manages an established business\nB. An individual who identifies a market gap or problem and starts a business to solve it\nC. A person who avoids all financial risk\nD. A person who sells only physical products\nAnswer: B. An individual who identifies a market gap or problem and starts a business to solve it\n\n3. An entrepreneur wants to be their own boss and decide their own goals. Which motivation is this?\nA. Legacy\nB. Social impact\nC. Autonomy\nD. Financial success\nAnswer: C. Autonomy\n\n4. Someone takes over an existing neighborhood store and concentrates on steady income and smooth daily operations. This person is mainly a:\nA. Business owner\nB. Scalable startup entrepreneur\nC. Innovative entrepreneur\nD. Social entrepreneur\nAnswer: A. Business owner\n\n5. When the market or customer preferences shift, which trait lets an entrepreneur change their strategies?\nA. Persistence\nB. Adaptability\nC. Decisiveness\nD. Curiosity\nAnswer: B. Adaptability\n\n6. By employing people from the community, a new business helps lower unemployment. Which societal role of entrepreneurship is this?\nA. Market dynamics\nB. Balanced regional development\nC. Job creation\nD. Standard of living\nAnswer: C. Job creation\n\n7. From day one, a venture is built for fast growth, high profit margins, and a model that can be repeated. Based on organizational scope, what type is it?\nA. Small business entrepreneurship\nB. Intrapreneurship\nC. Large company entrepreneurship\nD. Scalable startup entrepreneurship\nAnswer: D. Scalable startup entrepreneurship\n\n8. A staff member comes up with a new project or innovation inside the company that employs them. This illustrates:\nA. Buyer entrepreneurship\nB. Intrapreneurship/corporate entrepreneurship\nC. Imitative entrepreneurship\nD. Hustler entrepreneurship\nAnswer: B. Intrapreneurship/corporate entrepreneurship\n\n9. A business owner puts positive social or environmental change first, even ahead of profit at times. Which type of entrepreneurship is this?\nA. Social entrepreneurship\nB. Buyer entrepreneurship\nC. Small business entrepreneurship\nD. Imitative entrepreneurship\nAnswer: A. Social entrepreneurship\n\n10. Before taking a risk, a founder tests the idea, prepares for possible problems, and goes ahead only if the reward is worth it. Which misconception does this disprove?\nA. Entrepreneurs are born, not made\nB. You need a lot of money to start\nC. Entrepreneurs are fearless risk-takers\nD. A co-founder is necessary\nAnswer: C. Entrepreneurs are fearless risk-takers\n\n11. A clothing seller openly shares the real product quality, prices, shipping fees, and return policy. Which ethical principle does this best show?\nA. Accountability\nB. Transparency\nC. Persistence\nD. Autonomy\nAnswer: B. Transparency\n\n12. An entrepreneur picks the action that will do the most good for the most people. Which ethical decision-making framework is this?\nA. Virtue Ethics\nB. Rights-Based Framework\nC. Deontological Framework\nD. Utilitarian Framework\nAnswer: D. Utilitarian Framework\n\n13. Residents of a community struggle to get affordable transportation, and the community wants to know why. What is the main purpose of doing a needs assessment?\nA. To promote a product before identifying a problem\nB. To analyze gaps, their causes and effects, and possible solutions\nC. To guarantee that a new business will earn a profit\nD. To select a business name and logo\nAnswer: B. To analyze gaps, their causes and effects, and possible solutions\n\n14. Which needs assessment tool gathers data from many respondents through structured questions and works well for statistical analysis?\nA. Focus Group Discussion\nB. Observation\nC. Surveys and Questionnaires\nD. One-on-One Interviews\nAnswer: C. Surveys and Questionnaires\n\n15. To learn personal experiences and root causes that a survey might overlook, an entrepreneur holds in-depth conversations with community leaders. Which tool is this?\nA. Secondary Research\nB. Interviews\nC. Fishbone Diagram\nD. Observation\nAnswer: B. Interviews\n\n16. Six to twelve people talk about a community issue together to generate ideas and see where they agree or disagree. What is this called?\nA. Focus Group Discussion\nB. Secondary Research\nC. Survey\nD. Tree Analysis\nAnswer: A. Focus Group Discussion\n\n17. Rather than collecting new responses, an entrepreneur reviews census data, public records, reports, and earlier studies. Which method is this?\nA. Observation\nB. Interview\nC. Secondary Research\nD. Focus Group Discussion\nAnswer: C. Secondary Research\n\n18. What does the “head” of a Fishbone Diagram stand for?\nA. The proposed product\nB. The specific problem or effect being examined\nC. The available budget\nD. The final business opportunity\nAnswer: B. The specific problem or effect being examined\n\n19. Which statement correctly describes the roots and branches in Tree Analysis?\nA. Roots are symptoms; branches are causes\nB. Roots are solutions; branches are resources\nC. Roots are causes; branches are symptoms or effects\nD. Roots are customers; branches are competitors\nAnswer: C. Roots are causes; branches are symptoms or effects\n\n20. Which option lists the steps of the Needs Assessment Tool Process in the right order?\nA. Choose tools; define scope; convert insights; gather information; analyze data\nB. Define scope and objective; gather existing information; choose tools; analyze and prioritize data; convert insights into business opportunities\nC. Gather information; analyze data; define scope; choose tools; create a product\nD. Define scope; create a prototype; pitch the product; gather information; evaluate sales\nAnswer: B. Define scope and objective; gather existing information; choose tools; analyze and prioritize data; convert insights into business opportunities\n\n21. An entrepreneur notices a frustration in everyday life and builds a solution to it, which becomes the business idea. Which lens of idea generation is this?\nA. Solution-First\nB. Problem-First\nC. Cross-Pollination\nD. Internet Trend Translation\nAnswer: B. Problem-First\n\n22. A successful ride-sharing concept is applied to another industry, such as home cleaning. Which source of product ideas does this show?\nA. Pain Point Audit\nB. Personal Experience Mind Mapping\nC. Cross-Pollination\nD. Internet Trend Translation\nAnswer: C. Cross-Pollination\n\n23. To make an existing product simpler and cheaper, an entrepreneur takes out features that aren’t needed. Which SCAMPER approach is this?\nA. Substitute\nB. Modify\nC. Put to another use\nD. Eliminate\nAnswer: D. Eliminate\n\n24. A product description lists a bottle’s double-walled stainless-steel build and 500 ml capacity. These details are examples of:\nA. Benefits\nB. Features\nC. Target market\nD. Competitive advantage\nAnswer: B. Features\n\n25. Before launching, a business builds a working early version of an app, has users try it, collects feedback, and makes improvements. Which process is this?\nA. Product pitching\nB. Secondary research\nC. Product prototyping\nD. Tree Analysis **STI COLLEGE** **BMSH2601**\nAnswer: C. Product prototyping",
  "questions": [
   {
    "t": "mc",
    "q": "Entrepreneurship was called the “process of creative destruction” by which economist?",
    "a": [
     "Joseph Schumpeter",
     "Richard Cantillon",
     "Israel Kirzner",
     "John Elkington"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "Which of these best defines an entrepreneur?",
    "a": [
     "An individual who identifies a market gap or problem and starts a business to solve it",
     "A person who only manages an established business",
     "A person who avoids all financial risk",
     "A person who sells only physical products"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "An entrepreneur wants to be their own boss and decide their own goals. Which motivation is this?",
    "a": [
     "Autonomy",
     "Legacy",
     "Social impact",
     "Financial success"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "Someone takes over an existing neighborhood store and concentrates on steady income and smooth daily operations. This person is mainly a:",
    "a": [
     "Business owner",
     "Scalable startup entrepreneur",
     "Innovative entrepreneur",
     "Social entrepreneur"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "When the market or customer preferences shift, which trait lets an entrepreneur change their strategies?",
    "a": [
     "Adaptability",
     "Persistence",
     "Decisiveness",
     "Curiosity"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "By employing people from the community, a new business helps lower unemployment. Which societal role of entrepreneurship is this?",
    "a": [
     "Job creation",
     "Market dynamics",
     "Balanced regional development",
     "Standard of living"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "From day one, a venture is built for fast growth, high profit margins, and a model that can be repeated. Based on organizational scope, what type is it?",
    "a": [
     "Scalable startup entrepreneurship",
     "Small business entrepreneurship",
     "Intrapreneurship",
     "Large company entrepreneurship"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "A staff member comes up with a new project or innovation inside the company that employs them. This illustrates:",
    "a": [
     "Intrapreneurship/corporate entrepreneurship",
     "Buyer entrepreneurship",
     "Imitative entrepreneurship",
     "Hustler entrepreneurship"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "A business owner puts positive social or environmental change first, even ahead of profit at times. Which type of entrepreneurship is this?",
    "a": [
     "Social entrepreneurship",
     "Buyer entrepreneurship",
     "Small business entrepreneurship",
     "Imitative entrepreneurship"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "Before taking a risk, a founder tests the idea, prepares for possible problems, and goes ahead only if the reward is worth it. Which misconception does this disprove?",
    "a": [
     "Entrepreneurs are fearless risk-takers",
     "Entrepreneurs are born, not made",
     "You need a lot of money to start",
     "A co-founder is necessary"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "A clothing seller openly shares the real product quality, prices, shipping fees, and return policy. Which ethical principle does this best show?",
    "a": [
     "Transparency",
     "Accountability",
     "Persistence",
     "Autonomy"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "An entrepreneur picks the action that will do the most good for the most people. Which ethical decision-making framework is this?",
    "a": [
     "Utilitarian Framework",
     "Virtue Ethics",
     "Rights-Based Framework",
     "Deontological Framework"
    ],
    "topic": "The Nature and Concept of Entrepreneurship"
   },
   {
    "t": "mc",
    "q": "Residents of a community struggle to get affordable transportation, and the community wants to know why. What is the main purpose of doing a needs assessment?",
    "a": [
     "To analyze gaps, their causes and effects, and possible solutions",
     "To promote a product before identifying a problem",
     "To guarantee that a new business will earn a profit",
     "To select a business name and logo"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "Which needs assessment tool gathers data from many respondents through structured questions and works well for statistical analysis?",
    "a": [
     "Surveys and Questionnaires",
     "Focus Group Discussion",
     "Observation",
     "One-on-One Interviews"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "To learn personal experiences and root causes that a survey might overlook, an entrepreneur holds in-depth conversations with community leaders. Which tool is this?",
    "a": [
     "Interviews",
     "Secondary Research",
     "Fishbone Diagram",
     "Observation"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "Six to twelve people talk about a community issue together to generate ideas and see where they agree or disagree. What is this called?",
    "a": [
     "Focus Group Discussion",
     "Secondary Research",
     "Survey",
     "Tree Analysis"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "Rather than collecting new responses, an entrepreneur reviews census data, public records, reports, and earlier studies. Which method is this?",
    "a": [
     "Secondary Research",
     "Observation",
     "Interview",
     "Focus Group Discussion"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "What does the “head” of a Fishbone Diagram stand for?",
    "a": [
     "The specific problem or effect being examined",
     "The proposed product",
     "The available budget",
     "The final business opportunity"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "Which statement correctly describes the roots and branches in Tree Analysis?",
    "a": [
     "Roots are causes; branches are symptoms or effects",
     "Roots are symptoms; branches are causes",
     "Roots are solutions; branches are resources",
     "Roots are customers; branches are competitors"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "Which option lists the steps of the Needs Assessment Tool Process in the right order?",
    "a": [
     "Define scope and objective; gather existing information; choose tools; analyze and prioritize data; convert insights into business opportunities",
     "Choose tools; define scope; convert insights; gather information; analyze data",
     "Gather information; analyze data; define scope; choose tools; create a product",
     "Define scope; create a prototype; pitch the product; gather information; evaluate sales"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "An entrepreneur notices a frustration in everyday life and builds a solution to it, which becomes the business idea. Which lens of idea generation is this?",
    "a": [
     "Problem-First",
     "Solution-First",
     "Cross-Pollination",
     "Internet Trend Translation"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "A successful ride-sharing concept is applied to another industry, such as home cleaning. Which source of product ideas does this show?",
    "a": [
     "Cross-Pollination",
     "Pain Point Audit",
     "Personal Experience Mind Mapping",
     "Internet Trend Translation"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "To make an existing product simpler and cheaper, an entrepreneur takes out features that aren’t needed. Which SCAMPER approach is this?",
    "a": [
     "Eliminate",
     "Substitute",
     "Modify",
     "Put to another use"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "A product description lists a bottle’s double-walled stainless-steel build and 500 ml capacity. These details are examples of:",
    "a": [
     "Features",
     "Benefits",
     "Target market",
     "Competitive advantage"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   },
   {
    "t": "mc",
    "q": "Before launching, a business builds a working early version of an app, has users try it, collects feedback, and makes improvements. Which process is this?",
    "a": [
     "Product prototyping",
     "Product pitching",
     "Secondary research",
     "Tree Analysis **STI COLLEGE** **BMSH2601**"
    ],
    "topic": "Needs Assessment and Opportunity Identification"
   }
  ]
 }
];

  /* ---- 1. long questions and long options must fit a phone ---- */
  var css = document.createElement('style');
  css.id = 'bmsh2601-fit';
  css.textContent =
    '#qtext[data-len="l"]{font-size:21px!important;line-height:1.3!important}' +
    '#qtext[data-len="xl"]{font-size:18px!important;line-height:1.3!important}' +
    '#answers[data-long]{grid-template-columns:1fr!important;gap:10px!important}' +
    '#answers[data-long] .ans{min-height:0!important;padding:12px 14px!important;font-size:15px!important;line-height:1.25!important;text-align:left!important}' +
    '#answers .ans[data-len="xl"]{font-size:13px!important}';
  document.head.appendChild(css);

  var queued = false;
  function fit() {
    queued = false;
    var qt = document.getElementById('qtext');
    if (qt) {
      var n = qt.textContent.length;
      if (n > 150) qt.setAttribute('data-len', 'xl');
      else if (n > 90) qt.setAttribute('data-len', 'l');
      else qt.removeAttribute('data-len');
    }
    var boxes = document.querySelectorAll('#answers');
    for (var i = 0; i < boxes.length; i++) {
      var max = 0, btns = boxes[i].querySelectorAll('.ans');
      for (var j = 0; j < btns.length; j++) {
        var len = btns[j].textContent.length;
        if (len > max) max = len;
        if (len > 80) btns[j].setAttribute('data-len', 'xl'); else btns[j].removeAttribute('data-len');
      }
      if (max > 38) boxes[i].setAttribute('data-long', ''); else boxes[i].removeAttribute('data-long');
    }
  }
  new MutationObserver(function () {
    if (!queued) { queued = true; requestAnimationFrame(fit); }
  }).observe(document.body, { childList: true, subtree: true, characterData: true });

  /* ---- 2. add the handouts once per account ---- */
  var tries = 0, working = false, done = false;
  try { console.log('BMSH2601 handout script loaded'); } catch (e) {}
  function refresh() {
    if (typeof window.soloLoadLessons === 'function') window.soloLoadLessons(true);
  }
  function localUid(uid) {
    var s = String(uid || ''), h = 2166136261;
    for (var i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619); }
    return 'u' + (h >>> 0).toString(36);
  }
  function installSet(AI, uid, rows, set) {
    var key = 'rv_bmsh2601_' + (set.id ? set.id + '_' : '') + localUid(uid);
    try { if (localStorage.getItem(key)) return Promise.resolve(false); } catch (e) {}
    var have = (rows || []).filter(function (r) { return r.title === set.title; })[0];
    var p;
    if (have) {
      /* exists but its questions are missing (an earlier save was interrupted): fill them in */
      if (Array.isArray(have.questions) && have.questions.length) p = Promise.resolve(false);
      else p = AI.saveLessonQuestions(have.id, set.questions).then(function () { return true; });
    } else {
      p = AI.saveLesson({ title: set.title, sourceName: 'BMSH2601_Pre_Test_Post_Test_Questionnaire.docx', kind: 'docx', text: set.body })
        .then(function (l) { return AI.saveLessonQuestions(l.id, set.questions); })
        .then(function () { return true; });
    }
    return p.then(function (added) {
      try { localStorage.setItem(key, '1'); } catch (e) {}
      return added;
    });
  }
  function ensure() {
    var AI = window.RVAI;
    if (working || !AI || !AI.canUse || !AI.canUse() || !AI.listLessons || !AI.userId) return;
    working = true;
    var before = AI.lesson, added = false;
    AI.userId().then(function (uid) {
      return AI.listLessons().then(function (rows) {
        var chain = Promise.resolve();
        SETS.forEach(function (set) {
          chain = chain.then(function () {
            return installSet(AI, uid, rows, set).then(function (a) { if (a) added = true; });
          });
        });
        return chain;
      });
    }).then(function () {
      if (added) {
        if (!before && AI.forgetLesson) AI.forgetLesson();
        refresh();
      }
      done = true;
    }).catch(function (e) { try { console.warn('BMSH2601 handout:', e && (e.message || e)); } catch (x) {} })
      .then(function () { working = false; });
  }
  var timer = setInterval(function () {
    if (done || ++tries > 120) return clearInterval(timer);
    ensure();
  }, 2500);
})();
