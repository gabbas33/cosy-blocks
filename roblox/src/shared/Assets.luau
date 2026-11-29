--!strict
-- Identifiants d'assets Roblox. Laisse "" tant que l'image ou le son n'est pas importé :
-- le jeu dessine alors une version de secours avec des formes Roblox (déjà jouable).
-- Les PNG à importer sont dans le dossier assets/ du projet (voir README).

return table.freeze({
	-- coussins de cuir par couleur : violet, rouge, vert, jaune, bleu, orange
	Cushions = { "", "", "", "", "", "" },
	CushionsGray = { "", "", "", "", "", "" },
	Heart = "",
	Crown = "",
	Leather = "", -- tuile de fond (cuir sable)

	-- sons : par défaut, des sons intégrés à Roblox (rien à importer). Tu peux les remplacer par
	-- "rbxassetid://…" ; "" = silence. L'effacement monte d'une note à chaque niveau de combo.
	Sounds = {
		Pick = "rbxasset://sounds/clickfast.wav",
		Place = "rbxasset://sounds/button.wav",
		Clear = "rbxasset://sounds/electronicpingshort.wav",
		Combo = "rbxasset://sounds/electronicpingshort.wav",
		Perfect = "rbxasset://sounds/victory.wav",
		Rescue = "rbxasset://sounds/electronicpingshort.wav",
		GameOver = "",
	},
})
