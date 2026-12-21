extends SceneTree
func _initialize():
 print(ClassDB.class_get_integer_constant_list("ENetConnection"))
 print(ClassDB.class_get_property_list("ENetMultiplayerPeer",true))
 quit()
