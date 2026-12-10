local D = { actions = {} }
function D:registerAction(name, def) self.actions[name] = def end
return D
