--!strict
-- Réglages du jeu. Répliqué aux clients : rien de secret ici.

return table.freeze({
	GAME_NAME = "Cosy Blocks",
	DATASTORE_NAME = "CosyBlocks_v1",
	AUTOSAVE_INTERVAL = 60,
	DIRECTOR_BUDGET = 0.025, -- secondes de réflexion max par trio côté serveur
	BOARD_BROADCAST_INTERVAL = 0.5, -- envoi des grilles aux amis
	MAX_PLAYERS_HINT = 8, -- à régler dans les paramètres du lieu (Studio)
})
